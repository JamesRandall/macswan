#!/usr/bin/env python3
"""Draws the pictures for the programs that come with MacSwan, and writes out their tunes, for its assembler.

    Tools/programs/art.py      writes resources/programs/lib/{hello,moths,cygnets}.inc
"""
import math, os, random
LIB = os.path.join(os.path.dirname(os.path.abspath(__file__)), '../../resources/programs/lib/')
BAYER = [[0, 8, 2, 10], [12, 4, 14, 6], [3, 11, 1, 9], [15, 7, 13, 5]]
HEX = '.123456789ABCDEF'

def shade(v, n, x, y):
    """0 to 1 as one of n shades, with dots where it's in between."""
    v = max(0, min(.9999, v)) * (n - 1)
    return min(n - 1, int(v) + (v % 1 > (BAYER[y % 4][x % 4] + .5) / 16))
def data(b, wide=32):
    return ''.join('    db ' + ','.join(f'{x}' for x in b[i:i + wide]) + '\n' for i in range(0, len(b), wide))
def tile(dot, colour):
    """Eight by eight: two nibbles to a byte for colour, or two bytes to a row for greys."""
    out = []
    for y in range(8):
        r = [dot(x, y) for x in range(8)]
        out += [r[i] << 4 | r[i + 1] for i in range(0, 8, 2)] if colour else [sum((p >> b & 1) << (7 - x) for x, p in enumerate(r)) for b in range(2)]
    return out
def tiles(dot, w, h, colour, turned=False):
    """All of a picture's tiles, in rows. Turned, it's for a console held upright: what's up is right."""
    d = (lambda x, y: dot(y, h - 1 - x)) if turned else dot
    if turned: w, h = h, w
    return [b for ty in range(0, h, 8) for tx in range(0, w, 8) for b in tile(lambda x, y: d(tx + x, ty + y), colour)]
def drawn(text):
    """A picture from rows of figures and dots."""
    r = [l.strip() for l in text.strip().split('\n')]
    assert len({len(l) for l in r}) == 1, [len(l) for l in r]
    return (lambda x, y: HEX.index(r[y][x])), len(r[0]), len(r)
def halved(text):
    """The same, where the right half's the left's reflection."""
    return drawn('\n'.join(l.strip() + l.strip()[::-1] for l in text.strip().split('\n')))
def rgb(c, by=1.0, to=(0, 0, 0)):
    return sum(max(0, min(15, round(to[i] + (int(c[i], 16) - to[i]) * by))) << (8 - i * 4) for i in range(3))
def colours(*c, by=1.0, to=(0, 0, 0)):
    c = list(c) + ['000'] * (16 - len(c))
    return '    dw ' + ','.join(f'0{rgb(x, by, to):03X}h' for x in c) + '\n'
def ramp(a, b, n):
    return [''.join(f'{round(int(a[k], 16) + (int(b[k], 16) - int(a[k], 16)) * i / max(1, n - 1)):X}' for k in range(3)) for i in range(n)]
def write(name, says, text):
    open(LIB + name, 'w').write(f'; {says} Made by Tools/programs/art.py.\n\n' + text)

# MARK: Tunes

SCALE = {n: i for i, n in enumerate(['c', 'c#', 'd', 'd#', 'e', 'f', 'f#', 'g', 'g#', 'a', 'a#', 'b'])}
def tune(name, tempo, *parts):
    """Up to three parts and drums. "g4 2" is a note and how many steps it lasts; "- 4" is a rest; in the drums' part x, s and k are a hat, a snare and a kick."""
    s = f'{name}:\n    db {tempo}\n    dw ' + ', '.join(f'.part{i}' if i < len(parts) else '0' for i in range(4)) + '\n'
    lengths = []
    for i, p in enumerate(parts):
        w = p.replace('|', ' ').split()
        out, n = [], 0
        for a, l in zip(w[::2], w[1::2]):
            v = 0 if a == '-' else ' xsk'.index(a) if i == 3 else 1 + SCALE[a[:-1]] + 12 * (int(a[-1]) - 2)
            out += [v, int(l)]
            n += int(l)
        lengths.append(n)
        s += f'.part{i}:\n' + data(out + [255])
    # (They all have to come round together.)
    assert all(max(lengths) % n == 0 for n in lengths), (name, lengths)
    return s

# MARK: Letters, five dots by seven, and one more below for those that hang

LETTERS = '''
  ..... ..... ..... ..... ..... ..... .....
! ..#.. ..#.. ..#.. ..#.. ..#.. ..... ..#..
" .#.#. .#.#. ..... ..... ..... ..... .....
# .#.#. .#.#. ##### .#.#. ##### .#.#. .#.#.
$ ..#.. .#### #.#.. .###. ..#.# ####. ..#..
% ##..# ##.#. ..#.. .#... #.##. ..##. .....
& .##.. #..#. .##.. .#.#. #..#. #..#. .##.#
' ..#.. ..#.. ..... ..... ..... ..... .....
( ...#. ..#.. .#... .#... .#... ..#.. ...#.
) .#... ..#.. ...#. ...#. ...#. ..#.. .#...
* ..... ..#.. #.#.# .###. #.#.# ..#.. .....
+ ..... ..#.. ..#.. ##### ..#.. ..#.. .....
, ..... ..... ..... ..... ..... .##.. ..#.. .#...
- ..... ..... ..... ##### ..... ..... .....
. ..... ..... ..... ..... ..... .##.. .##..
/ ....# ...#. ...#. ..#.. .#... .#... #....
0 .###. #...# #..## #.#.# ##..# #...# .###.
1 ..#.. .##.. ..#.. ..#.. ..#.. ..#.. .###.
2 .###. #...# ....# ...#. ..#.. .#... #####
3 .###. #...# ....# ..##. ....# #...# .###.
4 ...#. ..##. .#.#. #..#. ##### ...#. ...#.
5 ##### #.... ####. ....# ....# #...# .###.
6 ..##. .#... #.... ####. #...# #...# .###.
7 ##### ....# ...#. ...#. ..#.. ..#.. ..#..
8 .###. #...# #...# .###. #...# #...# .###.
9 .###. #...# #...# .#### ....# ...#. .##..
: ..... .##.. .##.. ..... .##.. .##.. .....
; ..... ..... .##.. .##.. ..... .##.. ..#.. .#...
< ...#. ..#.. .#... #.... .#... ..#.. ...#.
= ..... ..... ##### ..... ##### ..... .....
> .#... ..#.. ...#. ....# ...#. ..#.. .#...
? .###. #...# ....# ..##. ..#.. ..... ..#..
@ .###. #...# #.### #.#.# #.##. #.... .###.
A .###. #...# #...# ##### #...# #...# #...#
B ####. #...# #...# ####. #...# #...# ####.
C .###. #...# #.... #.... #.... #...# .###.
D ####. #...# #...# #...# #...# #...# ####.
E ##### #.... #.... ####. #.... #.... #####
F ##### #.... #.... ####. #.... #.... #....
G .###. #...# #.... #.### #...# #...# .###.
H #...# #...# #...# ##### #...# #...# #...#
I .###. ..#.. ..#.. ..#.. ..#.. ..#.. .###.
J ..### ...#. ...#. ...#. ...#. #..#. .##..
K #...# #..#. #.#.. ##... #.#.. #..#. #...#
L #.... #.... #.... #.... #.... #.... #####
M #...# ##.## #.#.# #.#.# #...# #...# #...#
N #...# ##..# ##..# #.#.# #..## #..## #...#
O .###. #...# #...# #...# #...# #...# .###.
P ####. #...# #...# ####. #.... #.... #....
Q .###. #...# #...# #...# #.#.# #..#. .##.#
R ####. #...# #...# ####. #.#.. #..#. #...#
S .#### #.... #.... .###. ....# ....# ####.
T ##### ..#.. ..#.. ..#.. ..#.. ..#.. ..#..
U #...# #...# #...# #...# #...# #...# .###.
V #...# #...# #...# #...# #...# .#.#. ..#..
W #...# #...# #...# #.#.# #.#.# ##.## #...#
X #...# #...# .#.#. ..#.. .#.#. #...# #...#
Y #...# #...# .#.#. ..#.. ..#.. ..#.. ..#..
Z ##### ....# ...#. ..#.. .#... #.... #####
[ .###. .#... .#... .#... .#... .#... .###.
\\ #.... .#... .#... ..#.. ...#. ...#. ....#
] .###. ...#. ...#. ...#. ...#. ...#. .###.
^ ..#.. .#.#. #...# ..... ..... ..... .....
_ ..... ..... ..... ..... ..... ..... #####
` .#... ..#.. ..... ..... ..... ..... .....
a ..... ..... .###. ....# .#### #...# .####
b #.... #.... ####. #...# #...# #...# ####.
c ..... ..... .###. #.... #.... #.... .###.
d ....# ....# .#### #...# #...# #...# .####
e ..... ..... .###. #...# ##### #.... .###.
f ..##. .#... ####. .#... .#... .#... .#...
g ..... ..... .#### #...# #...# .#### ....# .###.
h #.... #.... ####. #...# #...# #...# #...#
i ..#.. ..... .##.. ..#.. ..#.. ..#.. .###.
j ...#. ..... ..##. ...#. ...#. ...#. #..#. .##..
k #.... #.... #..#. #.#.. ##... #.#.. #..#.
l .##.. ..#.. ..#.. ..#.. ..#.. ..#.. .###.
m ..... ..... ##.#. #.#.# #.#.# #.#.# #.#.#
n ..... ..... ####. #...# #...# #...# #...#
o ..... ..... .###. #...# #...# #...# .###.
p ..... ..... ####. #...# #...# ####. #.... #....
q ..... ..... .#### #...# #...# .#### ....# ....#
r ..... ..... #.##. ##..# #.... #.... #....
s ..... ..... .#### #.... .###. ....# ####.
t .#... .#... ####. .#... .#... .#... ..##.
u ..... ..... #...# #...# #...# #...# .####
v ..... ..... #...# #...# #...# .#.#. ..#..
w ..... ..... #...# #.#.# #.#.# #.#.# .#.#.
x ..... ..... #...# .#.#. ..#.. .#.#. #...#
y ..... ..... #...# #...# #...# .#### ....# .###.
z ..... ..... ##### ...#. ..#.. .#... #####
'''
font = {}
for line in LETTERS.split('\n')[1:-1]:
    font[line[0]] = ([[c == '#' for c in r] for r in line[2:].split(' ')] + [[False] * 5])[:8]
order = [chr(c) for c in range(32, 123)]
assert all(c in font and len(font[c]) == 8 for c in order)
def letters(colour, turned=False):
    """All of them: 1 for a letter, and 2 for its shadow."""
    out = []
    for c in order:
        g = font[c]
        on = lambda x, y: 0 <= x < 5 and 0 <= y < 8 and g[y][x]
        out += tiles(lambda x, y: 1 if on(x - 1, y) else 2 if on(x - 2, y - 1) else 0, 8, 8, colour, turned)
    return 'Font:\n' + data(out)

# MARK: Hello: a lake in the evening, and a swan on it

# 0 is the sky, which changes on every line. 1 and 2 are letters. 3-6 far hills, 7-9 near ones, 10-13 water, 14-15 reeds.
FAR = lambda x: 66 - 11 * math.sin(x / 224 * 6.28 + .6) - 5 * math.sin(x / 224 * 6.28 * 3) - 2 * math.sin(x / 224 * 6.28 * 7 + 2)
NEAR = lambda x: 80 - 7 * math.sin(x / 224 * 6.28 * 2 + 3.5) - 2.2 * math.sin(x / 224 * 6.28 * 9)
SHORE = 90
def lake(x, y):
    if y >= SHORE:
        # What's above, upside down and broken up; lighter where the sky is.
        up = SHORE - (y - SHORE) * 1.25 + (math.sin(y * 1.9) * 1.6)
        ripple = math.sin(x * .16 + y * 1.3) + math.sin(x * .07 - y * .8)
        v = .62 - (y - SHORE) / 54 * .5 + ripple * .1
        if up > NEAR(x): v -= .34
        elif up > FAR(x): v -= .16
        return 10 + shade(v, 4, x, y)
    if y > NEAR(x):
        return 7 + shade(.85 - (y - NEAR(x)) / 14 + (.3 if (x * 7 + y * 13) % 11 == 0 else 0), 3, x, y)
    if y > FAR(x):
        # Lit from the left, where the sun's going down.
        slope = FAR(x + 2) - FAR(x - 2)
        return 3 + shade(.5 - slope * .22 - (y - FAR(x)) / 60, 4, x, y)
    return 0
reeds = random.Random(4)
REEDS = [(reeds.choice([reeds.uniform(0, 40), reeds.uniform(184, 224)]), reeds.uniform(18, 40), reeds.uniform(-.25, .25)) for _ in range(26)]
def title(x, y):
    """Hello, four times the size, with its corners off."""
    x, y = x - 53, y - 12
    on = lambda x, y: 0 <= x < 120 and 0 <= y < 28 and x % 24 < 20 and font['Hello'[x // 24]][y // 4][x % 24 // 4]
    def solid(x, y):
        if not on(x, y): return False
        dx, dy = {0: -1, 3: 1}.get(x % 24 % 4, 0), {0: -1, 3: 1}.get(y % 4, 0)
        return not (dx and dy and not on(x + dx, y) and not on(x, y + dy))
    return 1 if solid(x, y) else 2 if solid(x - 1, y - 1) or solid(x - 2, y - 2) else 0
def scene(x, y):
    if title(x, y): return title(x, y)
    for rx, tall, lean in REEDS:
        up = 144 - y
        if up < tall:
            at = rx + lean * up * up / 26
            if abs(x - at) < .8: return 14
            if tall - 10 < up < tall - 3 and abs(x - at) < 1.7: return 15
    return lake(x, y)
swan, SW, SH = drawn('''
    ................................
    .......1111.....................
    ......1EEEE1....................
    .....1EEEEEE1...................
    ...111EE1EEE1...................
    ..19991EEEEE1...................
    .1999911EEEE1...................
    ..111..1EEEE1...................
    ........1EEE1...................
    .......1EEEE1...................
    ......1EEEE1....................
    ......1EEE1......1111111........
    .....1EEEE1...111DDDDDDE111.....
    .....1EEEE1.11DDDDDEEEEEEEE111..
    .....1EEEE11DDDDEEEEEEEEEEEEEE1.
    .....1EEEEEDDDEEEEEEEECCEEEEEEE1
    .....1EEEEEEDEEEEEECCCEEEEEEEE1.
    ......1EEEEEEEEECCCCEEEEEEEEE1..
    ......1CEEEEEEEEEEEEEEEEEECE1...
    .......1CCEEEEEEEEEEEEEECCB1....
    ........1BCCCEEEEEEECCCCBB1.....
    .........11BBCCCCCCCCBBB11......
    ...........11BBBBBBBBB11........
    .............111111111..........
''')
HILLS = ramp('324', '748', 4) + ['122', '233', '354'] + ['235', '458', '88A', 'EB9'] + ['112', '521']
s = letters(True)
s += 'Lake:\n' + data(tiles(scene, 224, 144, True))
# Three buttons' worth of dots, for the ones on the console: not pressed, and pressed.
def button(held):
    def dot(x, y):
        dx, dy = (x - 7.5) / 7.6, (y - 7.5) / 7.6
        r = dx * dx + dy * dy
        if r > 1: return 0
        if r > .72: return 1
        light = .6 - dx * .3 - dy * .4
        return (8 if held else 3) + shade(light, 4, x, y)
    return dot
s += 'Buttons:\n' + data(tiles(button(False), 16, 16, True) + tiles(button(True), 16, 16, True))
s += 'Swan:\n' + data(tiles(swan, SW, SH, True))
s += 'Colours:\n' + colours('000', 'FFF', '213', *HILLS)
s += 'SwanColours:\n' + colours('000', '324', '000', '000', '000', '000', '000', '000', '000', 'E72', '000', '88B', 'BBD', 'DDE', 'FFF', '000')
s += 'ButtonColours:\n' + colours('000', '223', '000', '557', '779', '9AC', 'CDE', '000', 'B52', 'E83', 'FB5', 'FE9')
sky = []
stops = [(0, '114'), (.28, '337'), (.55, 'B58'), (.78, 'F96'), (1, 'FD8')]
for y in range(144):
    t = min(1, y / 74)
    i = min(max(k for k in range(5) if stops[k][0] <= t), 3)
    (t0, a), (t1, b) = stops[i], stops[i + 1]
    f = (t - t0) / (t1 - t0)
    wobble = (BAYER[y % 4][1] + .5) / 16 - .5
    sky.append(sum(max(0, min(15, round(int(a[k], 16) + (int(b[k], 16) - int(a[k], 16)) * f + wobble * .5))) << (8 - 4 * k) for k in range(3)))
s += 'Sky:\n' + ''.join('    dw ' + ','.join(f'0{v:03X}h' for v in sky[i:i + 16]) + '\n' for i in range(0, 144, 16))
s += tune('Evening', 9,
    'e4 6 g4 2 a4 4 g4 4 | e4 6 d4 2 c4 8 | d4 6 e4 2 g4 4 e4 4 | d4 12 - 4 | e4 6 g4 2 a4 4 c5 4 | b4 6 a4 2 g4 8 | a4 4 g4 4 e4 4 d4 4 | c4 12 - 4',
    'c3 2 g3 2 e4 2 g3 2 c3 2 g3 2 e4 2 g3 2 | a2 2 e3 2 c4 2 e3 2 a2 2 e3 2 c4 2 e3 2 | f2 2 c3 2 a3 2 c3 2 f2 2 c3 2 a3 2 c3 2 | g2 2 d3 2 b3 2 d3 2 g2 2 d3 2 b3 2 d3 2 |'
    'c3 2 g3 2 e4 2 g3 2 c3 2 g3 2 e4 2 g3 2 | e3 2 b3 2 g4 2 b3 2 e3 2 b3 2 g4 2 b3 2 | f2 2 c3 2 a3 2 c3 2 g2 2 d3 2 b3 2 d3 2 | c3 2 g3 2 e4 2 g3 2 c3 2 g3 2 e4 2 g3 2',
    'c2 16 | a2 16 | f2 16 | g2 16 | c2 16 | e2 16 | f2 8 g2 8 | c2 16')
write('hello.inc', 'A lake, a swan, buttons, letters and a tune.', s)

# MARK: Moths: a garden at night, round a lantern

# 0 is clear. 1 and 2 are letters. 3-12 are how light the grass is, and 13-15 flowers.
plants = random.Random(7)
FLOWERS = [(plants.randint(14, 210), plants.randint(14, 126), plants.randint(13, 15)) for _ in range(46)]
FLOWERS = [f for f in FLOWERS if math.hypot(f[0] - 112, (f[1] - 72) * 1.15) > 34]
BLADES = {(plants.randint(0, 223), plants.randint(0, 143)): plants.uniform(.05, .16) for _ in range(2600)}
def garden(x, y):
    for fx, fy, c in FLOWERS:
        if abs(x - fx) + abs(y - fy) == 1: return c
        if x == fx and y == fy: return 12
    far = math.hypot(x - 111.5, (y - 75.5) * 1.15)
    light = max(0, 1.02 - (far / 118) ** .75)
    edge = min(x, 223 - x, y - 8, 143 - y)
    leaf = 9 + 2.4 * math.sin(x * .42) * math.sin(y * .42 + 1) + 1.5 * math.sin(x * .9 + y * .7)
    if edge < leaf:
        # A hedge all round, in clumps, with the light on what faces it.
        clump = math.sin(x * .8 + math.sin(y * .5) * 2) * math.sin(y * .8 + math.sin(x * .5) * 2)
        return 3 + shade(light * .5 + clump * .09 + (.12 if edge > leaf - 2 else 0), 10, x, y)
    light += BLADES.get((x, y), 0) + BLADES.get((x, y + 1), 0) * .7 - .03
    if 17 < far < 28:
        # Paving, in a ring.
        a = math.atan2(y - 75.5, x - 111.5) / 6.283 * 14
        gap = min(a % 1, 1 - a % 1) * far * .45
        light += .13 if gap > .7 and 18.2 < far < 26.8 else -.3
    return 3 + shade(light, 10, x, y)
lamp, LW, LH = halved('''
    ........
    .......2
    ......23
    ....2233
    ...23334
    ..222222
    ...26777
    ...26788
    ...26788
    ...26788
    ...26788
    ...26788
    ...26788
    ...26777
    ..222222
    ..233344
    ...22222
    ......23
    ......23
    ......23
    ......23
    .....223
    ....2233
    ...22222
''')
keeper = [drawn(t) for t in ('''
    ................
    .....11111......
    ....1556661.....
    ...155566661....
    .11555666666111.
    1555555666666661
    .11111111111111.
    ...14444441.....
    ...14141441.....
    ....144441......
    ...1223331......
    ..122233331.....
    ..122233331.....
    ..122233331.....
    ...1122111......
    ....77.77.......
''', '''
    .....11111......
    ....1556661.....
    ...155566661....
    .11555666666111.
    1555555666666661
    .11111111111111.
    ...14444441.....
    ...14141441.....
    ....144441......
    ...1223331......
    ..122233331.....
    ..122233331.....
    ..122233331.....
    ..1112211111....
    ...77...77......
    ................
''')]
moth = [halved(t) for t in ('''
    ........
    ......1.
    .11....1
    1331...1
    134311.2
    13443312
    .1344332
    ..133332
    ...13332
    ..133412
    .1344312
    .134431.
    ..1331..
    ...11...
    ........
    ........
''', '''
    ........
    ......1.
    .......1
    ....11.1
    ...13312
    ...13432
    ....1332
    ....1332
    .....132
    ....1332
    ...13412
    ...1331.
    ....11..
    ........
    ........
    ........
''')]
puff = [drawn(t)[0] for t in ('''
    ........
    ..111...
    .12221..
    .122221.
    .122221.
    ..12221.
    ...111..
    ........
''', '''
    .11..11.
    1.....11
    ........
    1......1
    1......1
    ........
    11.....1
    .11..11.
''', '''
    ........
    ...1....
    ..121...
    .12321..
    ..121...
    ...1....
    ........
    ........
''', '''
    ...1....
    ...21...
    ..121...
    ..1221..
    .12331..
    .123321.
    .123321.
    ..1221..
''')]
s = letters(True)
s += 'Garden:\n' + data(tiles(garden, 224, 144, True))
s += 'Lamp:\n' + data(tiles(lamp, LW, LH, True))
def small(*pictures):
    return data([b for p, w, h in pictures for b in tiles(p, w, h, True)])
s += 'Things:      ; four to a picture: the keeper twice, a moth twice, then a puff of air, stars, a firefly and a flame\n'
s += small(*keeper, *moth, *((p, 8, 8) for p in puff))
s += 'GardenColours:      ; as the light goes: a set for each of its six\n'
for flame in range(6):
    v = .34 + .66 * flame / 5
    grass = ramp('012', '063', 5)[:4] + ramp('175', 'DD6', 6)
    row = colours('000', '000', '000', *grass, 'F9B', 'EEF', 'B9F', by=v, to=(0, 0, 1.5)).split(',')
    s += ','.join(['    dw 0012h', '0FFFh', '0012h'] + row[3:])      # (But not the letters.)
s += 'LampColours:\n' + colours('000', '000', '213', '656', 'A98', '000', '532', 'C83', 'FC6')
s += 'KeeperColours:\n' + colours('000', '112', '267', '4AA', 'FCA', 'FE8', 'DA5', '421')
s += 'MothColours:\n' + colours('000', '213', 'A88', 'CBB', 'FEE') + colours('000', '312', '845', 'E77', 'FD9')
s += 'PuffColours:\n' + colours('000', 'ACE', 'FFF', 'FFF') + colours('000', '9F5', 'EFA', 'FFF') + colours('000', 'F62', 'FC4', 'FFD')
s += tune('Garden_', 9,
    'a4 3 c5 1 b4 2 a4 2 e4 8 | f4 3 a4 1 g4 2 f4 2 e4 8 | d4 3 f4 1 e4 2 d4 2 a4 4 g#4 4 | a4 2 e4 2 c4 2 e4 2 a3 4 - 4 |'
    'a4 3 c5 1 d5 2 c5 2 b4 4 g4 4 | c5 3 e5 1 d5 2 c5 2 b4 4 g#4 4 | a4 2 c5 2 b4 2 g#4 2 a4 2 e4 2 f4 2 d4 2 | e4 6 g#4 2 a4 4 - 4',
    'a3 2 e3 2 c4 2 e3 2 a3 2 e3 2 c4 2 e3 2 | f3 2 c4 2 a3 2 c4 2 c3 2 g3 2 e3 2 g3 2 | d3 2 a3 2 f3 2 a3 2 e3 2 b3 2 g#3 2 b3 2 | a3 2 e3 2 c4 2 e3 2 a3 2 e3 2 c4 2 e3 2 |'
    'f3 2 c4 2 a3 2 c4 2 g3 2 d4 2 b3 2 d4 2 | a3 2 e3 2 c4 2 e3 2 e3 2 b3 2 g#3 2 b3 2 | f3 2 c4 2 a3 2 c4 2 d3 2 a3 2 f3 2 a3 2 | e3 2 b3 2 g#3 2 b3 2 a3 2 e3 2 a3 2 e3 2',
    'a2 6 a2 2 a2 8 | f2 6 f2 2 c2 8 | d2 6 d2 2 e2 8 | a2 6 a2 2 a2 4 g2 4 | f2 6 f2 2 g2 8 | a2 6 a2 2 e2 8 | f2 8 d2 8 | e2 8 a2 8',
    'k 4 x 2 x 2 s 4 x 2 x 2')
s += tune('Dark', 12, 'a4 4 g4 4 e4 4 d4 4 | c4 4 d4 2 c4 2 a3 8 | - 32', 'a3 8 e3 8 | f3 8 a2 8 | - 32', 'a2 16 | f2 8 a2 8 | - 32')
write('moths.inc', 'A garden, its keeper, moths, letters and tunes.', s)

# MARK: Cygnets (held upright, so all of these are turned: what's up is right)

# In four shades: 0 is water, 1 and 2 letters and lines, and 3 what's lightest.
grain = random.Random(11)
WATER = [[(grain.randint(0, 6), grain.randint(0, 7), grain.randint(2, 4)) for _ in range(n)] for n in (0, 1, 1, 2)]
def water(k):
    return lambda x, y: 1 if any(y == wy and wx <= x < wx + n for wx, wy, n in WATER[k]) else 0
TUFTS = [[(grain.randint(0, 7), grain.randint(0, 7)) for _ in range(3)] for _ in range(4)]
def grass(x, y, k=0):
    """Tufts: a dark stroke with a light one beside it."""
    for tx, ty in TUFTS[k]:
        if (x - tx) % 8 == 0 and (y - ty) % 8 < 2: return 2
        if (x - tx) % 8 == 1 and (y - ty) % 8 == 0 and k % 2: return 3
    return 1
def bank(at, k):
    """The left bank, as far across as `at` says it goes on each row: a dark edge and a bit of light on the water."""
    def dot(x, y):
        edge = at(y) + (y * 5 % 3 - 1) * .7
        return grass(x, y, k) if x < edge - 1 else 3 if x < edge else 2 if x < edge + 1.2 else 0
    return dot
SLOPES = [
    ('straight', lambda y: 4),
    ('further in, inner', lambda y: 4 + (7 - y)), ('further in, outer', lambda y: 4 + (7 - y) - 8),
    ('further out, inner', lambda y: 4 - (7 - y)), ('further out, outer', lambda y: 4 - (7 - y) + 8),
]
mirrored = lambda dot: lambda x, y: dot(7 - x, y)
rock, RW, RH = drawn('''
    ................
    ......2222......
    ....22333322....
    ...2333333312...
    ..233333331112..
    ..233333311112..
    .23333331111122.
    .23333111111122.
    .23331111111122.
    .23311111111222.
    .21111111111222.
    ..2111111122222.
    ..2222222222222.
    .11222222222211.
    ..111111111111..
    ................
''')
lily, _, _ = drawn('''
    ........
    ..2222..
    .211112.
    21111332
    2111....
    21111332
    .211112.
    ..2222..
''')
# The swan and what follows it are seen from above. 0 is clear; 1 is dark, 2 shade and 3 white.
above, AW, AH = halved('''
    ........
    .......1
    ......12
    ......13
    ......13
    ......13
    .....113
    ...11333
    ..133333
    ..133333
    ..133233
    ..133233
    ..132333
    ...13233
    ....1133
    ......11
''')
flying, _, _ = halved('''
    ........
    .......1
    ......12
    ......13
    11....13
    1331..13
    13331113
    .1333333
    .1323333
    ..132333
    ...11233
    .....133
    .....133
    ......13
    ......13
    .......1
''')
cygnet = [drawn(t)[0] for t in ('''
    ...11...
    ..1221..
    ..1221..
    .122221.
    12233221
    12233221
    .122221.
    ..1111..
''', '''
    ...11...
    ..1221..
    ..1221..
    .122221.
    .1233221
    12233221
    .1222221
    ..11111.
''', '''
    ........
    1......1
    .1.11.1.
    ........
    .1....1.
    1..11..1
    ........
    ........
''')]
s = letters(False, True)
s += 'River:      ; water, grass, the left bank and the right, a rock and a lily\n'
put = lambda dot, w=8, h=8: data(tiles(dot, w, h, False, True))
s += ''.join(put(water(k)) for k in range(4)) + ''.join(put(lambda x, y, k=k: grass(x, y, k)) for k in range(4))
s += ''.join(put(bank(at, 0)) for _, at in SLOPES) + ''.join(put(mirrored(bank(at, 0))) for _, at in SLOPES)
s += put(rock, RW, RH) + put(lily)
s += 'Birds:      ; the swan, and with its wings out; two of a cygnet; a splash\n'
s += put(above, AW, AH) + put(flying, AW, AH) + ''.join(put(c) for c in cygnet)
s += tune('Stream', 8,
    'g4 3 a4 1 b4 2 d5 2 | b4 3 a4 1 g4 4 | e4 3 g4 1 a4 2 b4 2 | a4 8 | g4 3 a4 1 b4 2 d5 2 | e5 3 d5 1 b4 4 | a4 3 b4 1 a4 2 f#4 2 | g4 8 |'
    'e5 3 d5 1 e5 2 g5 2 | d5 3 b4 1 g4 4 | c5 3 b4 1 a4 2 c5 2 | b4 8 | e5 3 d5 1 e5 2 g5 2 | d5 3 b4 1 g4 4 | a4 2 b4 2 a4 2 f#4 2 | g4 8',
    'g3 2 b3 2 d4 2 b3 2 | g3 2 b3 2 d4 2 b3 2 | c3 2 e3 2 g3 2 e3 2 | d3 2 f#3 2 a3 2 f#3 2 | g3 2 b3 2 d4 2 b3 2 | c3 2 e3 2 g3 2 e3 2 | d3 2 f#3 2 a3 2 f#3 2 | g3 2 b3 2 d4 2 b3 2 |'
    'c3 2 e3 2 g3 2 e3 2 | g3 2 b3 2 d4 2 b3 2 | a2 2 c3 2 e3 2 c3 2 | g3 2 b3 2 d4 2 b3 2 | c3 2 e3 2 g3 2 e3 2 | g3 2 b3 2 d4 2 b3 2 | d3 2 f#3 2 a3 2 f#3 2 | g3 2 b3 2 d4 2 b3 2',
    'g2 8 | g2 8 | c2 8 | d2 8 | g2 8 | c2 8 | d2 8 | g2 8 | c2 8 | g2 8 | a2 8 | g2 8 | c2 8 | g2 8 | d2 8 | g2 8',
    'k 2 x 2 s 2 x 2')
s += tune('Still', 14, 'b4 4 a4 2 g4 2 | e4 4 d4 4 | - 32', 'g3 8 | c3 8 | - 32', 'g2 8 | c2 4 g2 4 | - 32')
write('cygnets.inc', 'A river, a swan and its cygnets, letters and tunes.', s)
