import Foundation

/// What the wardrobe's ids are called. The names live here and not in
/// `wardrobe.json` so they go through the string catalog like every other word
/// in the app; `WardrobeTests` fails on an id without one.
nonisolated enum WardrobeNames {
    /// Pieces, by id.
    static let pieces: [String: LocalizedStringResource] = [
        "ribbon": "Ribbon",
        "sprout": "Sprout",
        "beanie": "Beanie",
        "beret": "Beret",
        "catears": "Cat Ears",
        "cap": "Cap",
        "flowers": "Flower Crown",
        "headphones": "Headphones",
        "party": "Party Hat",
        "bunny": "Bunny Ears",
        "straw": "Straw Hat",
        "grad": "Graduation Cap",
        "nursecap": "Nurse Cap",
        "witch": "Witch Hat",
        "horns": "Devil Horns",
        "tophat": "Top Hat",
        "frog": "Frog Hat",
        "nightcap": "Nightcap",
        "santa": "Santa Hat",
        "crown": "Crown",
        "halo": "Halo",
        "glasses": "Round Glasses",
        "star": "Star Sticker",
        "heartcheeks": "Heart Cheeks",
        "shades": "Pixel Glasses",
        "heartglasses": "Heart Glasses",
        "monocle": "Monocle",
        "bowtie": "Bow Tie",
        "scarf": "Scarf",
        "pearls": "Pearls",
        "bell": "Bell Collar",
        "tie": "Necktie",
        "stethoscope": "Stethoscope",
        "angel": "Angel Wings",
        "bat": "Bat Wings",
        "fairy": "Fairy Wings",
        "cape": "Cape",
        "cattail": "Cat Tail",
        "deviltail": "Devil Tail",
        "notes": "Music Notes",
        "sparkles": "Sparkles",
        "balloon": "Heart Balloon",
        "butterfly": "Butterfly",
    ]

    /// Colors, by the name `wardrobe.json` uses.
    static let colors: [String: LocalizedStringResource] = [
        "Autumn": "Autumn",
        "Berry": "Berry",
        "Black": "Black",
        "Blue": "Blue",
        "Brown": "Brown",
        "Crimson": "Crimson",
        "Daisies": "Daisies",
        "Denim": "Denim",
        "Forest": "Forest",
        "Garden": "Garden",
        "Ginger": "Ginger",
        "Gold": "Gold",
        "Green": "Green",
        "Gray": "Gray",
        "Ice": "Ice",
        "Leaf": "Leaf",
        "Lilac": "Lilac",
        "Match Piru": "Match Piru",
        "Midnight": "Midnight",
        "Mint": "Mint",
        "Mustard": "Mustard",
        "Navy": "Navy",
        "Night": "Night",
        "Oat": "Oat",
        "Peach": "Peach",
        "Pink": "Pink",
        "Plum": "Plum",
        "Red": "Red",
        "Rose": "Rose",
        "Rose gold": "Rose Gold",
        "Roses": "Roses",
        "Sage": "Sage",
        "Sakura": "Sakura",
        "Silver": "Silver",
        "Sky": "Sky",
        "Sunset": "Sunset",
        "Teal": "Teal",
        "Violet": "Violet",
        "Violets": "Violets",
        "White": "White",
    ]

    /// Styles, by id.
    static let styles: [String: LocalizedStringResource] = [
        "standard": "Standard",
        "curved": "Curved Brim",
        "flat": "Flat Brim",
        "back": "Backwards",
        "kitty": "Kitty",
    ]

    /// Whole outfits, by the name `wardrobe.json` uses.
    static let looks: [String: LocalizedStringResource] = [
        "Nurse": "Nurse",
        "Kitty": "Kitty",
        "Little devil": "Little Devil",
        "Angel": "Angel",
        "Scholar": "Scholar",
        "Dapper": "Dapper",
        "Witch": "Witch",
        "Garden": "Garden",
        "Winter": "Winter",
        "Music": "Music",
        "Party": "Party",
    ]

    /// Capsule colors, by id.
    static let capsules: [String: LocalizedStringResource] = [
        "classic": "Classic",
        "coral": "Coral",
        "mint": "Mint",
        "lilac": "Lilac",
        "sky": "Sky",
        "honey": "Honey",
        "berry": "Berry",
        "midnight": "Midnight",
    ]
}

nonisolated extension WardrobeCatalog.Piece {
    var title: LocalizedStringResource {
        WardrobeNames.pieces[id] ?? "Piece"
    }
}

nonisolated extension Outfit {
    /// The pieces worn, as VoiceOver reads them.
    var spokenPieces: String {
        pieces.compactMap { WardrobeCatalog.byID[$0].map { String(localized: $0.title) } }.formatted(.list(type: .and))
    }
}
