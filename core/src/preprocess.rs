//! What happens to a source file before it's assembled: includes, defines,
//! macros, repeats and conditions, each the way NASM has them.

use crate::expr::{self, Scope};
use std::collections::HashMap;
use std::path::{Path, PathBuf};

/// A line that's left, and where it came from.
#[derive(Clone, Debug)]
pub struct Source {
    pub text: String,
    pub file: usize,
    pub line: u32,
}

#[derive(Clone)]
struct Define {
    /// None if it's used without brackets.
    parameters: Option<Vec<String>>,
    text: String,
}
struct Macro {
    least: usize,
    most: usize,
    /// The last takes all that's left.
    greedy: bool,
    defaults: Vec<String>,
    body: Vec<Source>,
}

/// Follows quotes: whether a character is outside them.
#[derive(Default)]
pub struct Quote(Option<char>);
impl Quote {
    pub fn outside(&mut self, c: char) -> bool {
        match self.0 {
            Some(q) => {
                if q == c { self.0 = None }
                false
            }
            None => {
                if matches!(c, '"' | '\'' | '`') { self.0 = Some(c) }
                self.0.is_none()
            }
        }
    }
}
/// A line without its comment.
pub fn strip(l: &str) -> &str {
    let mut q = Quote::default();
    l.char_indices().find(|&(_, c)| q.outside(c) && c == ';').map_or(l, |(i, _)| &l[..i])
}
/// Splits at commas that aren't in quotes or brackets.
pub fn split(s: &str) -> Vec<String> {
    let (mut out, mut depth, mut q) = (vec![String::new()], 0, Quote::default());
    for c in s.chars() {
        if q.outside(c) {
            match c {
                '(' | '[' | '{' => depth += 1,
                ')' | ']' | '}' => depth -= 1,
                ',' if depth == 0 => {
                    out.push(String::new());
                    continue;
                }
                _ => {}
            }
        }
        out.last_mut().unwrap().push(c);
    }
    let out: Vec<String> = out.into_iter().map(|s| s.trim().to_string()).collect();
    if out == [""] { vec![] } else { out }
}
pub fn is_name(c: char) -> bool {
    c.is_ascii_alphanumeric() || "_.@?$#~".contains(c)
}
pub fn first_word(s: &str) -> (&str, &str) {
    let s = s.trim_start();
    let n = s.find(char::is_whitespace).unwrap_or(s.len());
    (&s[..n], s[n..].trim_start())
}
pub fn beside(path: Option<&Path>, name: &str) -> PathBuf {
    path.and_then(|p| p.parent()).unwrap_or(Path::new("")).join(name.replace('\\', "/"))
}

#[derive(Default)]
pub struct Preprocessor {
    files: Vec<String>,
    /// `%pragma macswan …`: ours, which NASM doesn't mind.
    pragmas: Vec<(String, String)>,
    out: Vec<Source>,
    defines: HashMap<String, Define>,
    macros: HashMap<String, Vec<Macro>>,
    /// Numbers that lines before have given names, for conditions.
    known: HashMap<String, i64>,
    /// Whether what's here counts, and whether some of this condition has.
    ifs: Vec<(bool, bool)>,
    count: u32,
    depth: u32,
    /// Files that come with it, for those that aren't on a disk.
    library: &'static [(&'static str, &'static str)],
}

struct Known<'a>(&'a HashMap<String, i64>);
impl Scope for Known<'_> {
    fn name(&self, n: &str) -> Option<i64> {
        self.0.get(n).copied()
    }
    fn read(&self, _: u32, _: u32) -> u32 {
        0
    }
}

impl Preprocessor {
    pub fn new(library: &'static [(&'static str, &'static str)]) -> Preprocessor {
        Preprocessor { library, ..Preprocessor::default() }
    }
    pub fn run(mut self, text: &str, path: Option<&Path>) -> Result<(Vec<Source>, Vec<String>, Vec<(String, String)>), String> {
        self.file(text, path)?;
        if !self.ifs.is_empty() {
            return Err("There’s an %if that never ends.".into());
        }
        Ok((self.out, self.files, self.pragmas))
    }
    fn file(&mut self, text: &str, path: Option<&Path>) -> Result<(), String> {
        self.depth += 1;
        if self.depth > 16 {
            return Err("The includes go round in circles.".into());
        }
        let file = self.files.len();
        self.files.push(path.map(|p| p.to_string_lossy().into_owned()).unwrap_or_default());
        let mut lines: Vec<Source> = vec![];
        let mut more = false;
        for (i, l) in text.lines().enumerate() {
            let (l, goes_on) = match l.strip_suffix('\\') { Some(l) => (l, true), None => (l, false) };
            match lines.last_mut().filter(|_| more) {
                Some(last) => last.text += l,
                None => lines.push(Source { text: l.into(), file, line: i as u32 + 1 }),
            }
            more = goes_on;
        }
        self.lines(&lines)?;
        self.depth -= 1;
        Ok(())
    }
    fn place(&self, s: &Source) -> String {
        match Path::new(&self.files[s.file]).file_name() { Some(f) => format!("{}, line {}", f.to_string_lossy(), s.line), None => format!("Line {}", s.line) }
    }

    /// The end of what starts before `from`, counting any inside it.
    fn end_of(lines: &[Source], from: usize, start: &[&str], end: &str) -> Option<usize> {
        let mut depth = 0;
        (from..lines.len()).find(|&i| {
            let w = first_word(strip(&lines[i].text)).0.to_lowercase();
            if start.contains(&w.as_str()) { depth += 1 }
            if w == end {
                if depth == 0 { return true }
                depth -= 1;
            }
            false
        })
    }

    fn lines(&mut self, lines: &[Source]) -> Result<(), String> {
        let mut i = 0;
        while i < lines.len() {
            let s = &lines[i];
            i += 1;
            let text = strip(&s.text).trim();
            let (word, rest) = first_word(text);
            let lower = word.to_lowercase();
            let on = self.ifs.iter().all(|f| f.0);
            let fail = |p: &Self, e: String| Err(format!("{}: {e}", p.place(s)));
            if let Some(d) = lower.strip_prefix('%').filter(|d| d.starts_with(|c: char| c.is_ascii_alphabetic())) {
                match d {
                    _ if d.starts_with("if") || d.starts_with("elif") => {
                        let new = d.starts_with("if");
                        if !new && self.ifs.is_empty() {
                            return fail(self, "There’s no %if for that.".into());
                        }
                        let (outer, done) = if new { (on, false) } else {
                            let f = self.ifs.pop().unwrap();
                            (self.ifs.iter().all(|f| f.0), f.1)
                        };
                        let yes = outer && !done && match self.condition(d.trim_start_matches("el").trim_start_matches("if"), rest) { Ok(v) => v, Err(e) => return fail(self, e) };
                        self.ifs.push((yes, yes || done));
                    }
                    "else" | "endif" => {
                        let Some(f) = self.ifs.pop() else { return fail(self, "There’s no %if for that.".into()) };
                        if d == "else" { self.ifs.push((!f.1, true)) }
                    }
                    "macro" | "imacro" => {
                        let Some(end) = Self::end_of(lines, i, &["%macro", "%imacro"], "%endmacro") else { return fail(self, "It’s never ended with %endmacro.".into()) };
                        if on {
                            let (name, r) = first_word(rest);
                            let (counts, defaults) = first_word(r);
                            let greedy = counts.ends_with('+');
                            let counts = counts.trim_end_matches('+');
                            let (least, most) = counts.split_once('-').unwrap_or((counts, counts));
                            let least = least.parse().unwrap_or(0);
                            let most = if most == "*" { usize::MAX } else { most.parse().unwrap_or(least) };
                            let list = self.macros.entry(name.to_lowercase()).or_default();
                            list.retain(|m| m.least != least);
                            list.push(Macro { least, most, greedy, defaults: split(defaults), body: lines[i..end].to_vec() });
                        }
                        i = end + 1;
                    }
                    "rep" => {
                        let Some(end) = Self::end_of(lines, i, &["%rep"], "%endrep") else { return fail(self, "It’s never ended with %endrep.".into()) };
                        if on {
                            let n = match self.value(rest) { Ok(v) => v, Err(e) => return fail(self, e) };
                            if n as i32 > 65536 {
                                return fail(self, "That’s too many times.".into());
                            }
                            for _ in 0..(n as i32).max(0) { self.lines(&lines[i..end])? }
                        }
                        i = end + 1;
                    }
                    _ if !on => {}
                    "define" | "idefine" | "xdefine" | "assign" => {
                        let end = rest.find(|c| !is_name(c)).unwrap_or(rest.len());
                        let (name, r) = rest.split_at(end);
                        let (parameters, text) = match r.strip_prefix('(').and_then(|r| r.split_once(')')) {
                            Some((p, t)) => (Some(split(p)), t.trim()),
                            None => (None, r.trim()),
                        };
                        let text = match d {
                            "assign" => match self.value(text) { Ok(v) => (v as i32).to_string(), Err(e) => return fail(self, e) },
                            "xdefine" => self.replace(text, 0),
                            _ => text.into(),
                        };
                        self.defines.insert(name.into(), Define { parameters, text });
                    }
                    "undef" => { self.defines.remove(rest); }
                    "include" => {
                        let name = rest.trim_matches(['"', '\'', '<', '>']);
                        if let Some(l) = self.library.iter().find(|l| l.0 == name || l.0.rsplit('/').next() == Some(name)) {
                            self.file(l.1, Some(Path::new(l.0)))?;
                            continue;
                        }
                        let p = beside(Some(Path::new(&self.files[s.file])), name);
                        // (From where the first file is, too: that's where NASM would have been started.)
                        let p = if p.exists() { p } else { beside(Some(Path::new(&self.files[0])), name) };
                        match std::fs::read(&p) {
                            Ok(b) => self.file(&String::from_utf8_lossy(&b), Some(&p))?,
                            Err(e) => return fail(self, format!("{name} can’t be read: {e}")),
                        }
                    }
                    "pragma" => if let ("macswan", r) = first_word(rest) {
                        let (k, v) = first_word(r);
                        self.pragmas.push((k.to_lowercase(), v.trim_matches('"').into()));
                    },
                    "error" | "fatal" => return fail(self, rest.trim_matches('"').into()),
                    "warning" | "use" | "line" | "push" | "pop" => {}
                    _ => return fail(self, format!("“{word}” isn’t something this assembler knows.")),
                }
                continue;
            }
            if !on || text.is_empty() {
                continue;
            }
            let done = self.replace(text, 0);
            self.one(s, &done)?;
        }
        Ok(())
    }

    /// A line that's ready, unless it uses a macro.
    fn one(&mut self, s: &Source, text: &str) -> Result<(), String> {
        let (mut word, mut rest) = first_word(text);
        // (There can be a label in front.)
        if let Some(colon) = text.find(':').filter(|&n| n > 0 && text[..n].trim_end().chars().all(is_name)) {
            let after = &text[colon + 1..];
            if self.macros.contains_key(&first_word(after).0.to_lowercase()) {
                self.out.push(Source { text: text[..=colon].into(), ..s.clone() });
                (word, rest) = first_word(after);
            }
        }
        let given = split(rest);
        let Some(list) = self.macros.get(&word.to_lowercase()) else {
            // Numbers with names are remembered, if they can be worked out already.
            let words: Vec<&str> = text.splitn(3, char::is_whitespace).collect();
            if let [n, _, _] = words[..] {
                let r = first_word(&text[n.len()..]);
                if r.0.eq_ignore_ascii_case("equ") {
                    if let Ok(v) = expr::eval(r.1, &Known(&self.known)) { self.known.insert(n.trim_end_matches(':').into(), v); }
                }
            }
            self.out.push(Source { text: text.into(), ..s.clone() });
            return Ok(());
        };
        let Some(m) = list.iter().find(|m| given.len() >= m.least && (given.len() <= m.most || m.greedy)) else {
            return Err(format!("{}: “{word}” wants {} things after it, not {}.", self.place(s), list[0].least, given.len()));
        };
        let mut given: Vec<String> = given;
        if m.greedy && given.len() > m.most {
            let last = given.split_off(m.most - 1).join(", ");
            given.push(last);
        }
        while given.len() < m.most.min(m.least + m.defaults.len()) { given.push(m.defaults[given.len() - m.least].clone()) }
        let given: Vec<String> = given.into_iter().map(|g| g.strip_prefix('{').and_then(|g| g.strip_suffix('}')).map_or(g.clone(), String::from)).collect();
        self.count += 1;
        let (body, count) = (m.body.clone(), self.count);
        self.depth += 1;
        if self.depth > 40 || count > 200_000 {
            return Err(format!("{}: that macro never ends.", self.place(s)));
        }
        let mut turned = 0;
        let mut made = vec![];
        for b in &body {
            let (w, r) = first_word(strip(&b.text));
            if w.eq_ignore_ascii_case("%rotate") {
                turned += r.trim().parse::<i32>().unwrap_or(0);
                continue;
            }
            made.push(Source { text: fill(&b.text, &given, count, turned), ..s.clone() });
        }
        self.lines(&made)?;
        self.depth -= 1;
        Ok(())
    }

    fn condition(&self, kind: &str, rest: &str) -> Result<bool, String> {
        let (kind, no) = match kind.strip_prefix('n') { Some(k) if !k.is_empty() && k != "um" => (k, true), _ => (kind, false) };
        let same = |fold: bool| {
            let l: Vec<String> = split(rest).iter().map(|s| self.replace(s, 0)).collect();
            l.len() == 2 && if fold { l[0].eq_ignore_ascii_case(&l[1]) } else { l[0] == l[1] }
        };
        Ok(no != match kind {
            "" => self.value(rest)? != 0,
            "def" => rest.split_whitespace().any(|n| self.defines.contains_key(n)),
            "macro" => self.macros.contains_key(&first_word(rest).0.to_lowercase()),
            "idn" => same(false),
            "idni" => same(true),
            "num" => expr::number(rest.trim_start_matches('-')).is_some(),
            "empty" => self.replace(rest, 0).trim().is_empty(),
            k => return Err(format!("“%if{k}” isn’t something this assembler knows.")),
        })
    }
    fn value(&self, e: &str) -> Result<i64, String> {
        expr::eval(&self.replace(e, 0), &Known(&self.known))
    }

    /// Puts what's defined where its name is.
    fn replace(&self, text: &str, depth: u32) -> String {
        if self.defines.is_empty() || depth > 32 {
            return text.into();
        }
        let mut out = String::new();
        let mut q = Quote::default();
        let mut i = 0;
        while let Some(c) = text[i..].chars().next() {
            if !q.outside(c) || !(c.is_ascii_alphabetic() || c == '_') {
                // (Numbers have letters in, that aren't names.)
                let n = if (c.is_ascii_digit() || c == '.') && q.0.is_none() { text[i..].find(|c| !is_name(c)).unwrap_or(text.len() - i) } else { c.len_utf8() };
                out += &text[i..i + n];
                i += n;
                continue;
            }
            let n = text[i..].find(|c| !is_name(c)).unwrap_or(text.len() - i);
            let word = &text[i..i + n];
            i += n;
            let Some(d) = self.defines.get(word) else {
                out += word;
                continue;
            };
            let mut body = d.text.clone();
            if let Some(names) = &d.parameters {
                let after = text[i..].trim_start();
                let Some(close) = after.strip_prefix('(').and_then(closing) else {
                    out += word;
                    continue;
                };
                let given = split(&after[1..=close]);
                i += text[i..].len() - after.len() + close + 2;
                body = words(&body, |w| names.iter().position(|n| n == w).map(|k| given.get(k).cloned().unwrap_or_default()));
            }
            if body != word { out += &self.replace(&body, depth + 1) } else { out += word }
        }
        out
    }
}

/// Where the bracket that closes this is.
fn closing(s: &str) -> Option<usize> {
    let mut depth = 0;
    s.char_indices().find(|&(_, c)| {
        depth += (c == '(') as i32 - (c == ')') as i32;
        depth < 0
    }).map(|c| c.0)
}
fn words(text: &str, f: impl Fn(&str) -> Option<String>) -> String {
    let mut out = String::new();
    let mut i = 0;
    while let Some(c) = text[i..].chars().next() {
        let n = if is_name(c) { text[i..].find(|c| !is_name(c)).unwrap_or(text.len() - i) } else { c.len_utf8() };
        let w = &text[i..i + n];
        out += &f(w).unwrap_or_else(|| w.into());
        i += n;
    }
    out
}
/// A macro's line, with what it was given in it: `%1`, `%{1}`, `%0` for how many, and `%%name` for a name of its own.
fn fill(text: &str, given: &[String], count: u32, turned: i32) -> String {
    let mut out = String::new();
    let mut rest = text;
    while let Some(i) = rest.find('%') {
        out += &rest[..i];
        rest = &rest[i + 1..];
        if let Some(r) = rest.strip_prefix('%').filter(|r| r.starts_with(is_name)) {
            out += &format!("..@{count}.");
            rest = r;
            continue;
        }
        let bracket = rest.starts_with('{');
        let r = if bracket { &rest[1..] } else { rest };
        let n = r.find(|c: char| !c.is_ascii_digit()).unwrap_or(r.len());
        match r[..n].parse::<i32>() {
            Ok(0) => out += &given.len().to_string(),
            Ok(k) => out += given.get((k - 1 + turned).rem_euclid(given.len().max(k as usize) as i32) as usize).map_or("", |g| g),
            Err(_) => {
                out.push('%');
                continue;
            }
        }
        rest = if bracket { r[n..].strip_prefix('}').unwrap_or(&r[n..]) } else { &r[n..] };
    }
    out + rest
}
