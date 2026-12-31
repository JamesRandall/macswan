import Foundation

/// MacSwan's Top 25: what to look out on your shelves. It's a guide, not
/// a shop: each lights up when your own copy of it is in the library.
struct Classic: Identifiable, Hashable {
    let rank: Int
    let title: String
    let year: Int
    let maker: String
    let genre: String
    let blurb: String
    /// What else it's been called: elsewhere, or by whoever named the file.
    var also: [String] = []
    let hue: Double
    /// It's for a WonderSwan Color, and not in shades of grey.
    var colour = false
    var console: String { colour ? "WonderSwan Color" : "WonderSwan" }
    var id: Int { rank }

    private static func plain(_ s: String) -> String {
        s.folding(options: .diacriticInsensitive, locale: nil).lowercased().replacingOccurrences(of: "&", with: "and").filter { $0.isLetter || $0.isNumber }
    }
    private static let byName: [String: Classic] = Dictionary(all.flatMap { c in ([c.title] + c.also).map { (plain($0), c) } }, uniquingKeysWith: { a, _ in a })

    /// By a file's name
    static func matching(title: String) -> Classic? { byName[plain(title)] }

    static let all: [Classic] = [
        .init(rank: 1, title: "Gunpey", year: 1999, maker: "Koto Laboratory", genre: "Puzzle", blurb: "Join the lines from one side to the other before they reach the top. It’s named after Gunpei Yokoi, who began the console and didn’t live to see it out.", hue: 0.57),
        .init(rank: 2, title: "Judgement Silversword", year: 2004, maker: "M-Kai", genre: "Shooter", blurb: "Written by one person on the console’s own home development kit, and so good it was sold as a cartridge. More bullets than you’d think it could hold.", also: ["Judgement Silversword - Rebirth Edition", "Judgement Silversword -Rebirth Edition-", "Judgement Silversword: Rebirth Edition"], hue: 0.6, colour: true),
        .init(rank: 3, title: "Final Fantasy", year: 2000, maker: "Square", genre: "Role-playing", blurb: "The first of them, drawn again from the beginning. It arrived the same day as the colour console, and sold a good many of them.", hue: 0.62, colour: true),
        .init(rank: 4, title: "Klonoa: Moonlight Museum", year: 1999, maker: "Namco", genre: "Platform puzzle", blurb: "Somebody has stolen the moon in pieces. Klonoa’s first outing in a pocket, with rooms full of doors, blocks and wind, one room at a time.", also: ["Kaze no Klonoa: Moonlight Museum", "Kaze no Klonoa - Moonlight Museum"], hue: 0.7),
        .init(rank: 5, title: "Riviera: The Promised Land", year: 2002, maker: "Bandai", genre: "Role-playing", blurb: "Angels, demons, and only so many things you can carry into each fight. It went on to other consoles, but it began here.", also: ["Riviera - The Promised Land", "Riviera - Yakusoku no Chi Riviera"], hue: 0.12, colour: true),
        .init(rank: 6, title: "Rhyme Rider Kerorican", year: 2000, maker: "Bandai", genre: "Rhythm", blurb: "She walks, the tune goes round, and you clear the way in time to it. From the people who’d taught a dog to rap.", hue: 0.33, colour: true),
        .init(rank: 7, title: "Makai Toushi SaGa", year: 2002, maker: "Square", genre: "Role-playing", blurb: "Up the tower between the worlds, with humans, mutants and monsters who eat what they beat. The Game Boy’s, coloured in.", hue: 0.03, colour: true),
        .init(rank: 8, title: "Dicing Knight Period", year: 2004, maker: "Qute", genre: "Action", blurb: "A knight, a tower that’s never the same twice, and dice to say how hard you hit. Another that began as a home-made one.", also: ["Dicing Knight", "Dicing Knight."], hue: 0.08, colour: true),
        .init(rank: 9, title: "Makaimura", year: 1999, maker: "Bandai", genre: "Platform", blurb: "Sir Arthur, a graveyard, and everything that’s in it. He still loses his armour in the first minute.", also: ["Makaimura for WonderSwan"], hue: 0.78),
        .init(rank: 10, title: "Mr. Driller", year: 2001, maker: "Namco", genre: "Puzzle", blurb: "Dig down through coloured blocks, mind what’s above you, and breathe.", also: ["Mr Driller"], hue: 0.95, colour: true),
        .init(rank: 11, title: "Final Fantasy IV", year: 2002, maker: "Square", genre: "Role-playing", blurb: "A dark knight thinks better of it. The biggest story the console was told.", hue: 0.66, colour: true),
        .init(rank: 12, title: "Final Fantasy II", year: 2001, maker: "Square", genre: "Role-playing", blurb: "The odd one: you get better at whatever you do, including being hit.", hue: 0.0, colour: true),
        .init(rank: 13, title: "Guilty Gear Petit 2", year: 2001, maker: "Sammy", genre: "Beat ’em up", blurb: "Very large swords and very small people. It’s quicker than it’s any right to be.", hue: 0.02, colour: true),
        .init(rank: 14, title: "Rockman & Forte", year: 1999, maker: "Bandai", genre: "Platform", blurb: "A challenger from the future, and two heroes to choose from. Mega Man in shades of grey.", also: ["Rockman & Forte Mirai kara no Chousensha", "Rockman & Forte - Mirai kara no Chousensha", "Rockman & Forte Mirai kara no Chōsensha"], hue: 0.55),
        .init(rank: 15, title: "Chocobo no Fushigi na Dungeon", year: 1999, maker: "Bandai", genre: "Dungeon", blurb: "A big yellow bird goes down a hole, and each time it’s a different hole.", also: ["Chocobo no Fushigi na Dungeon for WonderSwan"], hue: 0.14),
        .init(rank: 16, title: "Blue Wing Blitz", year: 2001, maker: "Square", genre: "Strategy", blurb: "Aeroplanes, taking turns, with fuel to think about, and height.", hue: 0.56, colour: true),
        .init(rank: 17, title: "Wild Card", year: 2001, maker: "Square", genre: "Role-playing", blurb: "The people, the towns, the monsters and the fights are all cards on a table. It’s stranger than it sounds.", hue: 0.1, colour: true),
        .init(rank: 18, title: "Beatmania for WonderSwan", year: 1999, maker: "Konami", genre: "Rhythm", blurb: "Samples, on this? It’s mostly the console showing what its second channel can do.", also: ["Beatmania"], hue: 0.85),
        .init(rank: 19, title: "Super Robot Taisen Compact 2", year: 2000, maker: "Banpresto", genre: "Strategy", blurb: "Thirty years of giant robots on one side, for once. In three cartridges, of which this is the first.", also: ["Super Robot Taisen Compact 2 Dai1bu: Chijō Hadō Hen", "Super Robot Taisen Compact 2 - Dai-1-bu - Chijou Gekidou Hen", "Super Robot Wars Compact 2"], hue: 0.99),
        .init(rank: 20, title: "Digimon Tamers: Battle Spirit", year: 2001, maker: "Bandai", genre: "Beat ’em up", blurb: "Knock the light out of them, and pick it up before they do. The best of a great many Digimon.", also: ["Digimon Tamers - Battle Spirit"], hue: 0.09, colour: true),
        .init(rank: 21, title: "Front Mission", year: 2002, maker: "Square", genre: "Strategy", blurb: "Walking tanks, taken apart one arm at a time.", hue: 0.24, colour: true),
        .init(rank: 22, title: "Romancing SaGa", year: 2001, maker: "Square", genre: "Role-playing", blurb: "Eight people to be, and a world that gets on with things while you’re elsewhere.", hue: 0.91, colour: true),
        .init(rank: 23, title: "Terrors", year: 1999, maker: "Bandai", genre: "Adventure", blurb: "Ghost stories, for the dark. The picture’s small and grey, and that helps.", hue: 0.75),
        .init(rank: 24, title: "Star Hearts", year: 2001, maker: "Bandai", genre: "Role-playing", blurb: "An action role-playing game nobody brought to anything else.", hue: 0.88, colour: true),
        .init(rank: 25, title: "Final Lap 2000", year: 2000, maker: "Bandai", genre: "Racing", blurb: "Grand Prix cars from Namco’s arcade series, in a pocket and in grey.", hue: 0.04),
    ]
}

/// A program that comes with MacSwan.
struct Included: Identifiable {
    let file: String, title: String, detail: String, about: String, hue: Double
    var id: String { file }
    var url: URL? { AppSettings.resource("programs/\(file)") }
    static let all: [Included] = [
        .init(file: "Hello.asm", title: "Hello", detail: "Demo · Colour", about: "A swan on a lake in the evening, a tune on the console’s four channels, and every button lit up as it’s pressed.", hue: 0.62),
        .init(file: "Moths.asm", title: "Moths", detail: "Game · Colour", about: "Keep a lantern alight. One set of buttons walks about, and the other blows puffs of air whichever way they point. A begins. The best score’s kept.", hue: 0.11),
        .init(file: "Cygnets.asm", title: "Cygnets", detail: "Game · Grey, held upright", about: "Down a river with the family behind you: collect the strays, and mind the banks. A begins, and flaps. It’s for the grey console on its end, so the picture’s turned.", hue: 0.55),
    ]
}
