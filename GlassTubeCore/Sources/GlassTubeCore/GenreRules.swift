import Foundation

// MARK: - GenreRules
//
// Data only: the English and French words and phrases that point to a genre, with a weight
// (1 = clear, 1.5 = very clear, 0.5 = a hint that needs another one). GenreClassifier folds
// case and accents and turns punctuation into spaces, for these terms and for the text it
// reads alike, and matches whole words or phrases: "jeu vidéo" matches "JEU VIDEO", and
// "let's play" matches "Let’s Play". Write terms in lowercase, as people write them.

enum GenreRules {
    typealias Term = (term: String, weight: Double)

    static let terms: [Genre: [Term]] = [
        .music: [
            ("official video", 1.5), ("official music video", 1.5), ("official audio", 1.5), ("clip officiel", 1.5),
            ("audio officiel", 1.5), ("lyrics", 1.5), ("lyric video", 1.5), ("paroles", 1), ("remix", 1.5),
            ("feat.", 1), ("album", 1), ("live session", 1), ("concert", 1), ("karaoke", 1.5), ("music", 1),
            ("musique", 1), ("song", 1), ("chanson", 1.5), ("acoustic", 1), ("dj set", 1.5), ("rap", 1),
            ("hip hop", 1), ("cover", 0.5), ("playlist", 0.5),
        ],
        .gaming: [
            ("gameplay", 1.5), ("let's play", 1.5), ("walkthrough", 1.5), ("speedrun", 1.5), ("minecraft", 1.5),
            ("fortnite", 1.5), ("playthrough", 1.5), ("soluce", 1.5), ("gaming", 1.5), ("jeu vidéo", 1.5),
            ("jeux vidéo", 1.5), ("video game", 1.5), ("roblox", 1.5), ("gamer", 1), ("esport", 1), ("esports", 1),
            ("playstation", 1), ("xbox", 1), ("nintendo", 1), ("ps5", 1), ("pokémon", 1), ("gta", 1),
        ],
        .news: [
            ("news", 1), ("actualités", 1), ("actualité", 1), ("breaking news", 1.5), ("journal télévisé", 1.5),
            ("politique", 1), ("politics", 1), ("élection", 1), ("elections", 1), ("gouvernement", 1),
            ("government", 1), ("headlines", 1), ("débat", 0.5), ("journal", 0.5), ("breaking", 0.5),
            ("reportage", 0.5),
        ],
        .sports: [
            ("sport", 1), ("sports", 1), ("football", 1), ("soccer", 1), ("basketball", 1), ("nba", 1.5),
            ("nfl", 1.5), ("tennis", 1), ("rugby", 1.5), ("highlights", 1), ("résumé du match", 1.5),
            ("champions league", 1.5), ("premier league", 1.5), ("ligue 1", 1.5), ("ufc", 1.5), ("boxing", 1),
            ("boxe", 1), ("cyclisme", 1), ("olympics", 1), ("jeux olympiques", 1.5), ("formula 1", 1),
        ],
        .comedy: [
            ("comedy", 1.5), ("comédie", 1), ("humour", 1.5), ("humor", 1.5), ("sketch", 1.5), ("stand up", 1.5),
            ("one man show", 1.5), ("prank", 1), ("blague", 1), ("funny", 1), ("drôle", 1), ("parodie", 1),
            ("parody", 1),
        ],
        .entertainment: [
            ("entertainment", 1.5), ("divertissement", 1.5), ("reaction", 1), ("réaction", 1), ("react", 1),
            ("challenge", 1), ("tv show", 1), ("émission", 1), ("late show", 1.5), ("celebrity", 1),
            ("célébrités", 1), ("people", 0.5),
        ],
        .film: [
            ("trailer", 1.5), ("bande annonce", 1.5), ("teaser", 1), ("movie", 1), ("film", 1), ("cinéma", 1),
            ("animation", 1), ("short film", 1.5), ("court métrage", 1.5), ("movie review", 1),
            ("critique film", 1.5), ("marvel", 1), ("pixar", 1), ("netflix", 0.5), ("scene", 0.5),
        ],
        .education: [
            ("lesson", 1), ("cours", 1), ("course", 1), ("lecture", 1), ("explained", 1), ("expliqué", 1),
            ("history", 1), ("histoire", 1), ("documentary", 1), ("documentaire", 1), ("learn", 1),
            ("apprendre", 1), ("math", 1), ("maths", 1), ("philosophy", 1), ("philosophie", 1), ("tedx", 1.5),
            ("exam", 1), ("school", 0.5), ("école", 0.5),
        ],
        .science: [
            ("science", 1.5), ("sciences", 1.5), ("physics", 1.5), ("physique", 1), ("astronomy", 1.5),
            ("astronomie", 1.5), ("space", 1), ("espace", 0.5), ("biology", 1.5), ("biologie", 1.5), ("nasa", 1.5),
            ("spacex", 1.5), ("chemistry", 1.5), ("chimie", 1.5), ("experiment", 1), ("black hole", 1.5),
            ("trou noir", 1.5), ("quantum", 1.5), ("quantique", 1.5), ("évolution", 0.5),
        ],
        .tech: [
            ("unboxing", 1.5), ("smartphone", 1.5), ("iphone", 1.5), ("android", 1.5), ("pc build", 1.5),
            ("tech", 1.5), ("technology", 1), ("technologie", 1), ("laptop", 1), ("ordinateur", 1), ("gadget", 1),
            ("macbook", 1.5), ("programming", 1.5), ("programmation", 1.5), ("coding", 1.5), ("linux", 1.5),
            ("samsung", 1), ("review", 0.5), ("test", 0.5), ("apple", 0.5), ("setup", 0.5),
        ],
        .howTo: [
            ("tutorial", 1.5), ("tutoriel", 1.5), ("tuto", 1.5), ("how to", 1), ("diy", 1.5), ("bricolage", 1.5),
            ("comment faire", 1.5), ("step by step", 1), ("astuce", 1), ("astuces", 1), ("repair", 1),
            ("réparation", 1), ("woodworking", 1.5), ("menuiserie", 1.5), ("tips", 0.5), ("guide", 0.5),
        ],
        .food: [
            ("recipe", 1.5), ("recette", 1.5), ("recettes", 1.5), ("cooking", 1.5), ("cuisine", 1), ("chef", 1),
            ("food", 1), ("baking", 1.5), ("pâtisserie", 1.5), ("street food", 1.5), ("mukbang", 1.5),
            ("restaurant", 1), ("dessert", 1), ("gâteau", 1), ("barbecue", 1),
        ],
        .travel: [
            ("travel", 1.5), ("voyage", 1.5), ("travel vlog", 1.5), ("road trip", 1.5), ("backpacking", 1.5),
            ("trip", 1), ("tourism", 1), ("tourisme", 1), ("visiter", 1), ("city tour", 1), ("things to do", 1),
            ("hotel", 1), ("visit", 0.5),
        ],
        .podcasts: [
            ("podcast", 1.5), ("interview", 1), ("entretien", 1), ("conversation", 1), ("discussion", 1),
            ("full episode", 1), ("radio", 1), ("episode", 0.5), ("épisode", 0.5), ("talk", 0.5), ("guest", 0.5),
            ("invité", 0.5),
        ],
        .lifestyle: [
            ("lifestyle", 1.5), ("vlog", 1), ("routine", 1), ("morning routine", 1.5), ("fashion", 1.5),
            ("makeup", 1.5), ("maquillage", 1.5), ("beauty", 1.5), ("beauté", 1.5), ("haul", 1.5),
            ("skincare", 1.5), ("home tour", 1.5), ("décoration", 1), ("minimalism", 1), ("dog", 0.5),
            ("chien", 0.5),
        ],
        .kids: [
            ("kids", 1.5), ("for kids", 1.5), ("pour enfants", 1.5), ("enfants", 1), ("children", 1),
            ("comptines", 1.5), ("nursery rhymes", 1.5), ("cartoon", 1), ("dessin animé", 1.5),
            ("peppa pig", 1.5), ("cocomelon", 1.5), ("toys", 1), ("jouets", 1), ("baby", 0.5), ("bébé", 0.5),
        ],
        .autos: [
            ("car", 1), ("cars", 1), ("voiture", 1.5), ("automobile", 1.5), ("test drive", 1.5),
            ("supercar", 1.5), ("motorcycle", 1.5), ("moto", 1), ("engine", 1), ("moteur", 1), ("drift", 1),
            ("tesla", 1), ("porsche", 1), ("bmw", 1), ("essai", 0.5), ("auto", 0.5),
        ],
        .fitness: [
            ("workout", 1.5), ("home workout", 1.5), ("fitness", 1.5), ("yoga", 1.5), ("musculation", 1.5),
            ("hiit", 1.5), ("cardio", 1.5), ("pilates", 1.5), ("stretching", 1.5), ("abdos", 1.5),
            ("course à pied", 1.5), ("entraînement", 1), ("exercise", 1), ("gym", 1), ("abs", 1), ("running", 1),
            ("exercice", 0.5),
        ],
        .other: [],
    ]
}
