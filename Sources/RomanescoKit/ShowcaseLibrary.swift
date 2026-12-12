import Foundation

/// Invented sample content for simulator use and public screenshots. It fills the
/// recipe library, the current week's plan, and the shopping list so every root
/// screen looks lived-in and the main features are visible: categories, ratings,
/// servings scaling, structured times, US cups that convert to grams, merged
/// shopping quantities, and aisle grouping. All text is original; nothing is
/// copied from a cookbook or website. Content is German like the primary UI.
public enum ShowcaseLibrary {
    public struct Dish: Sendable {
        public var name: String
        public var category: [String]
        public var servings: String
        public var prep: String
        public var cook: String
        public var rating: Int
        public var source: String
        public var ingredients: [String]
        public var steps: [String]
        public var notes: String
    }

    public static let householdName = "Unsere Küche"

    /// Ordered as they should appear in the category filter.
    public static let categoryNames = [
        "Abendessen", "Schnell", "Vegetarisch", "Suppen", "Backen", "Frühstück", "Für Gäste"
    ]

    public static let dishes: [Dish] = [
        Dish(name: "Gerösteter Romanesco mit Zitronen-Tahin", category: ["Abendessen", "Vegetarisch"],
             servings: "4 Portionen", prep: "PT15M", cook: "PT25M", rating: 5, source: "Eigene Kreation",
             ingredients: ["1 Romanesco", "400 g Kichererbsen aus der Dose", "3 EL Olivenöl", "1 TL geräuchertes Paprikapulver",
                           "3 EL Tahin", "1 Zitrone", "2 Knoblauchzehen", "1 Bund glatte Petersilie", "Salz", "Pfeffer"],
             steps: ["Ofen auf 220 °C vorheizen. Romanesco in Röschen teilen, Kichererbsen abgießen und trocken tupfen.",
                     "Beides mit Öl, Paprikapulver, Salz und Pfeffer mischen und auf einem Blech 25 Minuten rösten, bis die Ränder dunkel werden.",
                     "Tahin mit Zitronensaft, geriebenem Knoblauch und 4 EL kaltem Wasser glatt rühren.",
                     "Gemüse anrichten, mit der Sauce beträufeln und mit gehackter Petersilie bestreuen."],
             notes: "Schmeckt auch lauwarm als Salat."),
        Dish(name: "Spaghetti al limone", category: ["Abendessen", "Schnell", "Vegetarisch"],
             servings: "2 Portionen", prep: "PT5M", cook: "PT12M", rating: 4, source: "Familienrezept",
             ingredients: ["200 g Spaghetti", "1 Bio-Zitrone", "40 g Butter", "50 g Parmesan", "1 Handvoll Basilikum", "Salz", "Pfeffer"],
             steps: ["Spaghetti in reichlich Salzwasser al dente kochen, dabei eine Tasse Nudelwasser aufheben.",
                     "Butter in einer Pfanne schmelzen, Zitronenschale und -saft zugeben.",
                     "Nudeln mit etwas Nudelwasser und dem Parmesan in die Pfanne geben und schwenken, bis eine cremige Sauce entsteht.",
                     "Mit Pfeffer und Basilikum servieren."],
             notes: ""),
        Dish(name: "Linsen-Dal mit Kokosmilch", category: ["Abendessen", "Vegetarisch"],
             servings: "4 Portionen", prep: "PT10M", cook: "PT30M", rating: 5, source: "Eigene Kreation",
             ingredients: ["250 g rote Linsen", "1 Zwiebel", "2 Knoblauchzehen", "20 g Ingwer", "1 EL Currypulver",
                           "400 ml Kokosmilch", "400 g gehackte Tomaten", "200 g Babyspinat", "1 Limette", "200 g Basmatireis"],
             steps: ["Zwiebel, Knoblauch und Ingwer fein hacken und in etwas Öl glasig dünsten.",
                     "Currypulver kurz mitrösten, dann Linsen, Kokosmilch, Tomaten und 300 ml Wasser zugeben.",
                     "20 Minuten leise köcheln lassen, bis die Linsen zerfallen. Reis nach Packungsangabe garen.",
                     "Spinat unterheben, mit Limettensaft und Salz abschmecken und mit Reis servieren."],
             notes: "Lässt sich gut am Vortag vorbereiten."),
        Dish(name: "Ofengemüse mit Feta und Honig", category: ["Abendessen", "Schnell", "Vegetarisch"],
             servings: "3 Portionen", prep: "PT10M", cook: "PT30M", rating: 4, source: "Eigene Kreation",
             ingredients: ["2 Paprika", "1 Zucchini", "1 rote Zwiebel", "250 g Kirschtomaten", "200 g Feta", "2 EL Honig",
                           "3 EL Olivenöl", "1 TL getrockneter Oregano"],
             steps: ["Ofen auf 200 °C vorheizen. Gemüse in mundgerechte Stücke schneiden.",
                     "Mit Öl und Oregano mischen, Feta in die Mitte legen und 30 Minuten backen.",
                     "Mit Honig beträufeln und sofort servieren."],
             notes: ""),
        Dish(name: "Kürbissuppe mit Ingwer", category: ["Suppen", "Vegetarisch"],
             servings: "4 Portionen", prep: "PT15M", cook: "PT25M", rating: 5, source: "Familienrezept",
             ingredients: ["1 Hokkaido-Kürbis", "1 Zwiebel", "30 g Ingwer", "800 ml Gemüsebrühe", "200 ml Sahne",
                           "2 EL Kürbiskerne", "Kürbiskernöl", "Salz", "Muskatnuss"],
             steps: ["Kürbis entkernen und mit Schale würfeln. Zwiebel und Ingwer hacken.",
                     "Alles in einem Topf andünsten, mit Brühe ablöschen und 20 Minuten köcheln.",
                     "Sahne zugeben, fein pürieren und mit Salz und Muskat abschmecken.",
                     "Mit gerösteten Kürbiskernen und einigen Tropfen Kürbiskernöl servieren."],
             notes: "Hokkaido muss nicht geschält werden."),
        Dish(name: "Minestrone", category: ["Suppen", "Vegetarisch"],
             servings: "6 Portionen", prep: "PT20M", cook: "PT40M", rating: 4, source: "Familienrezept",
             ingredients: ["2 Karotten", "2 Stangen Staudensellerie", "1 Zwiebel", "1 Zucchini", "400 g weiße Bohnen aus der Dose",
                           "400 g gehackte Tomaten", "1,5 l Gemüsebrühe", "100 g kleine Nudeln", "2 EL Pesto", "Parmesan"],
             steps: ["Gemüse klein würfeln und in Olivenöl 5 Minuten anschwitzen.",
                     "Tomaten und Brühe zugeben und 25 Minuten köcheln lassen.",
                     "Bohnen und Nudeln zugeben und weitere 10 Minuten garen.",
                     "Jede Portion mit einem Klecks Pesto und Parmesan servieren."],
             notes: ""),
        Dish(name: "Schwedische Köttbullar", category: ["Abendessen", "Für Gäste"],
             servings: "4 Portionen", prep: "PT25M", cook: "PT20M", rating: 4, source: "Familienrezept",
             ingredients: ["500 g gemischtes Hackfleisch", "1 Ei", "3 EL Semmelbrösel", "1 Zwiebel", "250 ml Rinderbrühe",
                           "150 ml Sahne", "1 EL Preiselbeeren", "800 g festkochende Kartoffeln", "Salz", "Piment"],
             steps: ["Hackfleisch mit Ei, Semmelbröseln, fein geriebener Zwiebel, Salz und einer Prise Piment verkneten.",
                     "Walnussgroße Bällchen formen und rundum goldbraun braten. Kartoffeln kochen.",
                     "Bratensatz mit Brühe und Sahne ablöschen und zu einer sämigen Sauce einkochen.",
                     "Köttbullar in der Sauce erwärmen und mit Kartoffeln und Preiselbeeren servieren."],
             notes: ""),
        Dish(name: "Shakshuka", category: ["Frühstück", "Schnell", "Vegetarisch"],
             servings: "2 Portionen", prep: "PT10M", cook: "PT20M", rating: 5, source: "Eigene Kreation",
             ingredients: ["1 Zwiebel", "1 rote Paprika", "2 Knoblauchzehen", "1 TL Kreuzkümmel", "800 g gehackte Tomaten",
                           "4 Eier", "50 g Feta", "1 Bund Koriander", "Fladenbrot"],
             steps: ["Zwiebel und Paprika in Streifen schneiden und weich dünsten, Knoblauch und Kreuzkümmel zugeben.",
                     "Tomaten zugeben und 10 Minuten einkochen lassen.",
                     "Vier Mulden formen, Eier hineinschlagen und zugedeckt stocken lassen.",
                     "Mit Feta und Koriander bestreuen und mit Fladenbrot servieren."],
             notes: ""),
        Dish(name: "Fluffige Pancakes", category: ["Frühstück", "Backen"],
             servings: "8 Stück", prep: "PT10M", cook: "PT15M", rating: 5, source: "Aus den USA",
             ingredients: ["1 ½ cups all-purpose flour", "2 tbsp sugar", "2 tsp baking powder", "½ tsp salt",
                           "1 ¼ cups milk", "1 egg", "3 tbsp melted butter", "Ahornsirup", "Heidelbeeren"],
             steps: ["Mehl, Zucker, Backpulver und Salz mischen.",
                     "Milch, Ei und geschmolzene Butter verquirlen und nur kurz unter die trockenen Zutaten rühren.",
                     "Kleine Pfannkuchen bei mittlerer Hitze backen, bis sich Bläschen bilden, dann wenden.",
                     "Mit Ahornsirup und Heidelbeeren servieren."],
             notes: "Die Mengen sind in Cups angegeben – die metrische Ansicht rechnet sie um."),
        Dish(name: "Bananenbrot", category: ["Backen", "Frühstück"],
             servings: "1 Kastenform", prep: "PT15M", cook: "PT1H", rating: 4, source: "Aus den USA",
             ingredients: ["3 sehr reife Bananen", "⅓ cup melted butter", "¾ cup brown sugar", "1 egg", "1 tsp vanilla extract",
                           "1 tsp baking soda", "1 ½ cups all-purpose flour", "½ cup chopped walnuts"],
             steps: ["Ofen auf 175 °C vorheizen und eine Kastenform fetten.",
                     "Bananen zerdrücken und mit Butter, Zucker, Ei und Vanille verrühren.",
                     "Natron und Mehl unterheben, zum Schluss die Walnüsse.",
                     "Etwa 60 Minuten backen, bis ein Holzstäbchen sauber herauskommt."],
             notes: ""),
        Dish(name: "Zwetschgendatschi", category: ["Backen", "Für Gäste"],
             servings: "1 Blech", prep: "PT30M", cook: "PT40M", rating: 5, source: "Von Oma",
             ingredients: ["500 g Mehl", "1 Würfel Hefe", "250 ml lauwarme Milch", "60 g Zucker", "60 g weiche Butter",
                           "1 Ei", "1,5 kg Zwetschgen", "2 TL Zimt", "100 g Mandelblättchen"],
             steps: ["Hefe in der Milch auflösen und mit Mehl, Zucker, Butter und Ei zu einem glatten Teig kneten. 45 Minuten gehen lassen.",
                     "Zwetschgen entsteinen und vierteln.",
                     "Teig auf einem Blech ausrollen, dicht mit Zwetschgen belegen und mit Zimtzucker und Mandeln bestreuen.",
                     "Bei 180 °C etwa 40 Minuten backen."],
             notes: "Mit Schlagsahne servieren."),
        Dish(name: "Overnight Oats mit Beeren", category: ["Frühstück", "Schnell", "Vegetarisch"],
             servings: "2 Portionen", prep: "PT5M", cook: "", rating: 3, source: "Eigene Kreation",
             ingredients: ["100 g zarte Haferflocken", "250 ml Hafermilch", "150 g Joghurt", "1 EL Chiasamen", "1 EL Honig",
                           "150 g gemischte Beeren"],
             steps: ["Haferflocken, Hafermilch, Joghurt, Chiasamen und Honig verrühren.",
                     "Über Nacht abgedeckt im Kühlschrank quellen lassen.",
                     "Morgens mit Beeren toppen."],
             notes: ""),
        Dish(name: "Gnocchi mit Salbeibutter", category: ["Abendessen", "Schnell", "Vegetarisch"],
             servings: "2 Portionen", prep: "PT5M", cook: "PT10M", rating: 4, source: "Familienrezept",
             ingredients: ["500 g Gnocchi", "60 g Butter", "1 Bund Salbei", "50 g Parmesan", "Pfeffer"],
             steps: ["Gnocchi nach Packungsangabe garen.",
                     "Butter mit Salbeiblättern aufschäumen, bis sie nussig duftet.",
                     "Gnocchi in der Butter schwenken und mit Parmesan und Pfeffer servieren."],
             notes: ""),
        Dish(name: "Hähnchen-Curry mit Erdnuss", category: ["Abendessen"],
             servings: "4 Portionen", prep: "PT15M", cook: "PT25M", rating: 4, source: "Eigene Kreation",
             ingredients: ["500 g Hähnchenbrust", "1 rote Paprika", "1 Brokkoli", "2 EL rote Currypaste", "400 ml Kokosmilch",
                           "2 EL Erdnussbutter", "1 EL Sojasauce", "1 Limette", "50 g geröstete Erdnüsse", "200 g Jasminreis"],
             steps: ["Hähnchen in Streifen schneiden und scharf anbraten, herausnehmen.",
                     "Currypaste kurz anrösten, Kokosmilch, Erdnussbutter und Sojasauce einrühren.",
                     "Gemüse zugeben und 8 Minuten köcheln, dann das Hähnchen zurück in den Topf geben.",
                     "Mit Limettensaft abschmecken und mit Reis und Erdnüssen servieren."],
             notes: ""),
        Dish(name: "Flammkuchen mit Speck und Zwiebeln", category: ["Abendessen", "Für Gäste"],
             servings: "2 Bleche", prep: "PT20M", cook: "PT12M", rating: 5, source: "Aus dem Elsass",
             ingredients: ["250 g Mehl", "125 ml Wasser", "2 EL Öl", "200 g Schmand", "2 Zwiebeln", "150 g Speckwürfel", "Salz", "Pfeffer"],
             steps: ["Mehl, Wasser, Öl und Salz zu einem glatten Teig kneten und 15 Minuten ruhen lassen.",
                     "Ofen mit Blech auf höchster Stufe vorheizen. Zwiebeln in feine Ringe schneiden.",
                     "Teig hauchdünn ausrollen, mit Schmand bestreichen, mit Zwiebeln und Speck belegen.",
                     "10–12 Minuten knusprig backen."],
             notes: ""),
        Dish(name: "Tomatensuppe mit gerösteter Paprika", category: ["Suppen", "Schnell", "Vegetarisch"],
             servings: "4 Portionen", prep: "PT10M", cook: "PT20M", rating: 3, source: "Eigene Kreation",
             ingredients: ["1 kg reife Tomaten", "2 geröstete Paprika aus dem Glas", "1 Zwiebel", "2 Knoblauchzehen",
                           "500 ml Gemüsebrühe", "1 TL Zucker", "Basilikum", "Crème fraîche"],
             steps: ["Zwiebel und Knoblauch andünsten, Tomaten grob schneiden und zugeben.",
                     "Paprika und Brühe zugeben und 15 Minuten köcheln.",
                     "Fein pürieren, mit Zucker und Salz abschmecken.",
                     "Mit Crème fraîche und Basilikum servieren."],
             notes: ""),
        Dish(name: "Risotto mit Pilzen", category: ["Abendessen", "Vegetarisch", "Für Gäste"],
             servings: "4 Portionen", prep: "PT15M", cook: "PT30M", rating: 5, source: "Familienrezept",
             ingredients: ["300 g Risottoreis", "400 g braune Champignons", "1 Schalotte", "150 ml Weißwein", "1 l heiße Gemüsebrühe",
                           "50 g Butter", "60 g Parmesan", "Thymian"],
             steps: ["Pilze in Scheiben schneiden und kräftig anbraten, beiseitestellen.",
                     "Schalotte andünsten, Reis zugeben und glasig rösten, mit Wein ablöschen.",
                     "Nach und nach Brühe angießen und unter Rühren etwa 18 Minuten garen.",
                     "Pilze, Butter und Parmesan unterrühren und kurz ruhen lassen."],
             notes: ""),
        Dish(name: "Chocolate Chip Cookies", category: ["Backen"],
             servings: "24 Stück", prep: "PT15M", cook: "PT12M", rating: 5, source: "Aus den USA",
             ingredients: ["1 cup butter, softened", "¾ cup sugar", "¾ cup brown sugar", "2 eggs", "1 tsp vanilla extract",
                           "2 ¼ cups all-purpose flour", "1 tsp baking soda", "1 tsp salt", "2 cups chocolate chips"],
             steps: ["Ofen auf 190 °C vorheizen.",
                     "Butter mit beiden Zuckersorten cremig schlagen, Eier und Vanille unterrühren.",
                     "Mehl, Natron und Salz unterheben, zum Schluss die Schokolade.",
                     "Walnussgroße Kugeln auf ein Blech setzen und 10–12 Minuten backen."],
             notes: "Am Rand goldbraun, in der Mitte noch weich aus dem Ofen nehmen."),
        Dish(name: "Griechischer Bauernsalat", category: ["Schnell", "Vegetarisch"],
             servings: "2 Portionen", prep: "PT15M", cook: "", rating: 4, source: "Eigene Kreation",
             ingredients: ["1 Salatgurke", "4 Tomaten", "1 grüne Paprika", "1 rote Zwiebel", "100 g Kalamata-Oliven",
                           "200 g Feta", "4 EL Olivenöl", "1 EL Rotweinessig", "Oregano"],
             steps: ["Gemüse in grobe Stücke schneiden, Zwiebel in feine Ringe.",
                     "Mit Oliven mischen und mit Öl, Essig, Salz und Oregano anmachen.",
                     "Feta in einer Scheibe obenauf legen."],
             notes: ""),
        Dish(name: "Lachs mit Ofenkartoffeln und Dillsauce", category: ["Abendessen", "Für Gäste"],
             servings: "4 Portionen", prep: "PT15M", cook: "PT35M", rating: 4, source: "Familienrezept",
             ingredients: ["4 Lachsfilets", "1 kg kleine Kartoffeln", "2 EL Olivenöl", "200 g Joghurt", "1 Bund Dill",
                           "1 TL Senf", "1 Zitrone", "Salz", "Pfeffer"],
             steps: ["Kartoffeln halbieren, mit Öl und Salz mischen und bei 210 °C 25 Minuten rösten.",
                     "Lachs auf das Blech legen, salzen und weitere 10–12 Minuten garen.",
                     "Joghurt mit gehacktem Dill, Senf und Zitronensaft verrühren.",
                     "Alles zusammen anrichten."],
             notes: ""),
        Dish(name: "Käsespätzle mit Röstzwiebeln", category: ["Abendessen", "Vegetarisch"],
             servings: "4 Portionen", prep: "PT20M", cook: "PT20M", rating: 5, source: "Von Oma",
             ingredients: ["400 g Mehl", "4 Eier", "150 ml Mineralwasser", "250 g Bergkäse", "3 Zwiebeln", "30 g Butter",
                           "Schnittlauch", "Salz", "Muskatnuss"],
             steps: ["Mehl, Eier, Wasser, Salz und Muskat zu einem zähen Teig schlagen.",
                     "Teig portionsweise in kochendes Salzwasser schaben und aufschwimmen lassen.",
                     "Spätzle abwechselnd mit geriebenem Käse in eine Form schichten und im Ofen schmelzen lassen.",
                     "Zwiebeln in Butter goldbraun rösten und mit Schnittlauch darüber geben."],
             notes: ""),
        Dish(name: "Granola mit Nüssen", category: ["Frühstück", "Backen"],
             servings: "1 großes Glas", prep: "PT10M", cook: "PT25M", rating: 4, source: "Eigene Kreation",
             ingredients: ["300 g kernige Haferflocken", "100 g gemischte Nüsse", "50 g Kokoschips", "4 EL Ahornsirup",
                           "3 EL Kokosöl", "1 TL Zimt", "100 g getrocknete Aprikosen"],
             steps: ["Ofen auf 160 °C vorheizen.",
                     "Haferflocken, gehackte Nüsse und Kokos mit Sirup, Öl und Zimt mischen.",
                     "Auf einem Blech 25 Minuten backen, nach der Hälfte wenden.",
                     "Abkühlen lassen und mit gehackten Aprikosen mischen."],
             notes: ""),
        Dish(name: "Erbsensuppe mit Minze", category: ["Suppen", "Schnell", "Vegetarisch"],
             servings: "4 Portionen", prep: "PT5M", cook: "PT15M", rating: 3, source: "Eigene Kreation",
             ingredients: ["750 g TK-Erbsen", "1 Zwiebel", "800 ml Gemüsebrühe", "1 Bund Minze", "100 g Schmand", "Salz", "Pfeffer"],
             steps: ["Zwiebel andünsten, Erbsen und Brühe zugeben und 10 Minuten köcheln.",
                     "Minze zugeben und fein pürieren.",
                     "Mit Salz und Pfeffer abschmecken und mit Schmand servieren."],
             notes: ""),
        Dish(name: "Apfelstrudel", category: ["Backen", "Für Gäste"],
             servings: "8 Stücke", prep: "PT40M", cook: "PT40M", rating: 5, source: "Von Oma",
             ingredients: ["1 Packung Strudelteig", "1 kg säuerliche Äpfel", "80 g Rosinen", "60 g Zucker", "2 TL Zimt",
                           "60 g Semmelbrösel", "80 g Butter", "Puderzucker"],
             steps: ["Äpfel schälen, in dünne Scheiben schneiden und mit Rosinen, Zucker und Zimt mischen.",
                     "Semmelbrösel in der Hälfte der Butter rösten.",
                     "Teigblätter mit flüssiger Butter bestreichen, Brösel und Äpfel darauf verteilen und aufrollen.",
                     "Bei 190 °C etwa 40 Minuten backen und mit Puderzucker bestäuben."],
             notes: "")
    ]

    /// Dinner plan for the visible week as (day offset from the week start, dish name,
    /// multiplier). One day carries two dishes to show stacking; one is doubled. Dishes on the
    /// shopping list stay at whole multipliers so quantities read naturally.
    public static let weekPlan: [(day: Int, dish: String, multiplier: Decimal)] = [
        (0, "Linsen-Dal mit Kokosmilch", 1),
        (1, "Spaghetti al limone", 2),
        (2, "Gerösteter Romanesco mit Zitronen-Tahin", 1),
        (3, "Kürbissuppe mit Ingwer", 1),
        (4, "Flammkuchen mit Speck und Zwiebeln", 1),
        (5, "Risotto mit Pilzen", 1),
        (5, "Apfelstrudel", 1),
        (6, "Shakshuka", 1)
    ]

    /// Planned dishes whose ingredients are on the shopping list.
    public static let shoppingDishes = [
        "Linsen-Dal mit Kokosmilch", "Gerösteter Romanesco mit Zitronen-Tahin", "Risotto mit Pilzen"
    ]
    public static let manualShoppingItems = ["2 l Hafermilch", "Kaffeefilter", "Spülmittel", "6 Eier", "1 Baguette"]
    /// Items shown as already ticked off.
    public static let purchasedShoppingItems: Set<String> = ["Spülmittel", "1 Baguette"]

    /// Writes the showcase into an empty repository. Does nothing when a household
    /// already exists, so relaunching never duplicates or overwrites content.
    @discardableResult
    public static func install(
        into repository: any RecipeRepository,
        weekStart: LocalDate,
        calendar: Calendar = .current
    ) async throws -> Bool {
        guard try await repository.currentHousehold() == nil else { return false }
        let household = try await repository.createHousehold(name: householdName)
        var categoryIDs: [String: EntityID] = [:]
        for name in categoryNames {
            let category = try await repository.saveCategory(RecipeCategory(householdID: household.id, name: name, sortPosition: Int64(categoryIDs.count)))
            categoryIDs[name] = category.id
        }
        var recipes: [String: Recipe] = [:]
        // Spread creation dates so "recently added" orderings look natural.
        let now = Date()
        for (index, dish) in dishes.enumerated() {
            let created = now.addingTimeInterval(-Double(index) * 86_400 * 3)
            let recipe = Recipe(
                householdID: household.id,
                name: dish.name,
                rawIngredients: dish.ingredients.joined(separator: "\n"),
                directions: dish.steps.joined(separator: "\n\n"),
                notes: dish.notes,
                servingsText: dish.servings,
                prepTimeText: dish.prep,
                cookTimeText: dish.cook,
                rating: dish.rating,
                sourceName: dish.source,
                categoryIDs: dish.category.compactMap { categoryIDs[$0] },
                createdAt: created,
                updatedAt: created
            )
            recipes[dish.name] = try await repository.saveRecipe(recipe, expectedRevision: nil)
        }
        let start = weekStart.date(in: calendar)
        var positions: [Int: Int64] = [:]
        for entry in weekPlan {
            guard let recipe = recipes[entry.dish],
                  let day = calendar.date(byAdding: .day, value: entry.day, to: start) else { continue }
            let position = positions[entry.day, default: 0]
            positions[entry.day] = position + 1
            _ = try await repository.saveMeal(
                MealEntry(householdID: household.id, date: LocalDate(day, calendar: calendar),
                          position: position, recipeID: recipe.id, recipeTitleSnapshot: recipe.name,
                          multiplier: entry.multiplier),
                expectedRevision: nil
            )
        }
        for name in shoppingDishes {
            guard let recipe = recipes[name] else { continue }
            let multiplier = weekPlan.first { $0.dish == name }?.multiplier ?? 1
            // Leave out pantry staples, as one would when shopping.
            let selections = recipe.ingredientLines.map { line in
                IngredientSelection(line: line, selected: !["Salz", "Pfeffer"].contains(line.rawText))
            }
            _ = try await repository.addIngredients(recipe: recipe, selections: selections,
                                                     multiplier: multiplier, batchID: UUID())
        }
        for text in manualShoppingItems {
            var item = try await repository.addManualShoppingItem(text)
            if purchasedShoppingItems.contains(text) {
                item.purchased = true
                _ = try await repository.saveShoppingItem(item)
            }
        }
        return true
    }
}
