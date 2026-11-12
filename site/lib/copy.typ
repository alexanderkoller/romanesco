// All page text, English and German. Edit here; layout lives in page.typ.
// Every claim must be true of the app as it exists. Check the code before adding one.

#let en = (
  lang: "en",
  locale: "en_US",
  title: "Romanesco: a free recipe app for iPhone",
  description: "Romanesco keeps your recipes, weekly plan and shopping list in one place and shares them with everyone you cook with. Free, with no ads and no subscription.",
  nav: (features: "Features", download: "Download", privacy: "Privacy"),
  switch-label: "Deutsch",
  illustration: "Illustration, not a screenshot",
  cta-soon: "Coming soon to the App Store",
  cta-get: "Download on the App Store",
  hero: (
    kicker: "Recipe app for iPhone",
    title: [The recipe app for the kitchen you #html.span(class: "hl")[share].],
    lead: [Romanesco keeps your recipes, your weekly plan and your shopping list in one place, and shares all of it with the people you cook with.],
    note: [*Free.* No ads, no subscription, no account to create.],
    shot-alt: "A recipe in Romanesco, with ingredients and directions",
  ),
  features: (
    title: "Made for people who cook together",
    shared: (
      title: "One library, the whole household",
      body: [Invite the people you cook with, and everyone sees the same recipes, categories, weekly plan and shopping list. Each person keeps their own iCloud account. Romanesco doesn't run a server of its own and never asks you to sign up for anything.],
      shot-alt: "The shared recipe library in Romanesco",
    ),
    shopping: (
      title: "A shopping list that adds things up",
      body: [Send ingredients from any recipe to the list. The same ingredient from different recipes is combined, even when one recipe says millilitres and another says cups. Add your own items by hand whenever you like.],
      label: "From two recipes",
      rows: (
        ([Pancakes], [250 ml milk]),
        ([Pasta bake], [1 cup milk]),
        ([Pancakes], [2 onions]),
        ([Pasta bake], [1 onion]),
      ),
      result-label: "On your list",
      result: (([Milk], [490 ml]), ([Onions], [3])),
    ),
    aisles: (
      title: "Sorted the way you walk through the store",
      body: [Every supermarket is laid out differently, so you set the order. Drag the shopping categories into the sequence of your own store, and your list follows: everything grouped by category, top to bottom, so you cross the shop once. The order is saved for next week's list too.],
      hint: "Try it: drag a category by its handle, or use the arrows.",
      up: "Move up",
      down: "Move down",
      aisles: (
        ([Produce], "#5F7851", (([Onions], [3]), ([Bananas], [6]))),
        ([Bakery], "#A66A3F", (([Bread], [1]),)),
        ([Dairy], "#54748B", (([Milk], [490 ml]), ([Butter], [250 g]))),
        ([Meat & fish], "#A35B54", (([Salmon fillets], [2]),)),
        ([Frozen], "#587C9F", (([Peas], [500 g]),)),
        ([Pantry], "#7C617D", (([Flour], [180 g]), ([Pasta], [500 g]))),
      ),
    ),
    units: (
      title: "Units that match your kitchen",
      body: [Switch any recipe between metric and US units, or scale it up for guests. Romanesco turns cups into grams with a built-in chart of ingredient weights. For ingredients it doesn't know, Apple Intelligence on your iPhone suggests a weight. Nothing uncertain is hidden: you can confirm it, correct it, or keep the original measure.],
      label: "Recipe says",
      result-label: "Romanesco shows",
      rows: (
        ([1½ cups flour], [180 g flour], [From the weight chart: 120 g per cup. Confirm, correct or keep cups.]),
        ([1 cup milk], [240 ml milk], [Liquids convert by volume.]),
        ([1 cup tahini], [A weight suggested by Apple Intelligence], [Estimated on your iPhone. Confirm, correct or keep cups.]),
      ),
    ),
  ),
  migrate: (
    title: "Coming from another recipe app?",
    lead: [Bring your collection with you. Export it from your old app, open the file in Romanesco, and your recipes, categories and photos come across.],
    sources-label: "Import from",
    sources: ([Paprika (.paprikarecipes)],),
    points: (
      [Importing the same file twice doesn't create duplicates, and you get a summary of what was added, updated and skipped.],
      [Add single recipes from the web or from plain text. Romanesco reads your clipboard only when you tap Paste, and you review the recipe before saving it.],
    ),
  ),
  privacy: (
    title: "Yours, and only yours",
    body: [Your recipes live on your iPhone and in your own iCloud. There is no Romanesco account, no ads and no tracking, and the app works without a connection. You can export everything to a single backup file whenever you want.],
  ),
  closing: (
    title: "Free. No ads. No subscription.",
    body: [Romanesco costs nothing to download and nothing to use.],
  ),
  footer: (
    tagline: "Romanesco, a free recipe app for iPhone.",
    privacy: "Privacy",
    imprint: "Imprint",
  ),
)

#let de = (
  lang: "de",
  locale: "de_DE",
  title: "Romanesco: die kostenlose Rezepte-App für das iPhone",
  description: "Romanesco vereint Rezepte, Wochenplan und Einkaufsliste an einem Ort und teilt sie mit allen, mit denen du kochst. Kostenlos, ohne Werbung und ohne Abo.",
  nav: (features: "Funktionen", download: "Download", privacy: "Datenschutz"),
  switch-label: "English",
  illustration: "Illustration, kein Screenshot",
  cta-soon: "Bald im App Store",
  cta-get: "Laden im App Store",
  hero: (
    kicker: "Rezepte-App für das iPhone",
    title: [Die Rezepte-App für die Küche, die ihr #html.span(class: "hl")[teilt].],
    lead: [Romanesco vereint deine Rezepte, deinen Wochenplan und deine Einkaufsliste an einem Ort und teilt alles mit den Menschen, mit denen du kochst.],
    note: [*Kostenlos.* Ohne Werbung, ohne Abo, ohne Konto.],
    shot-alt: "Ein Rezept in Romanesco mit Zutaten und Zubereitung",
  ),
  features: (
    title: "Gemacht für alle, die zusammen kochen",
    shared: (
      title: "Eine Sammlung für den ganzen Haushalt",
      body: [Lade die Menschen ein, mit denen du kochst, und alle sehen dieselben Rezepte, Kategorien, denselben Wochenplan und dieselbe Einkaufsliste. Jeder behält sein eigenes iCloud-Konto. Romanesco betreibt keinen eigenen Server und verlangt keine Anmeldung.],
      shot-alt: "Die gemeinsame Rezeptsammlung in Romanesco",
    ),
    shopping: (
      title: "Eine Einkaufsliste, die mitrechnet",
      body: [Schicke Zutaten aus beliebigen Rezepten auf die Liste. Gleiche Zutaten aus verschiedenen Rezepten werden zusammengefasst, auch wenn das eine Rezept Milliliter und das andere Cups nennt. Eigene Einträge ergänzt du jederzeit von Hand.],
      label: "Aus zwei Rezepten",
      rows: (
        ([Pfannkuchen], [250 ml Milch]),
        ([Nudelauflauf], [1 Cup Milch]),
        ([Pfannkuchen], [2 Zwiebeln]),
        ([Nudelauflauf], [1 Zwiebel]),
      ),
      result-label: "Auf deiner Liste",
      result: (([Milch], [490 ml]), ([Zwiebeln], [3])),
    ),
    aisles: (
      title: "Sortiert, wie du durch den Laden gehst",
      body: [Jeder Supermarkt ist anders aufgebaut, also bestimmst du die Reihenfolge. Zieh die Einkaufskategorien in die Abfolge deines Ladens, und deine Liste folgt: alles nach Kategorie gruppiert, von oben nach unten, sodass du einmal durch den Markt gehst. Die Reihenfolge bleibt gespeichert, auch für die Liste der nächsten Woche.],
      hint: "Probier es aus: Zieh eine Kategorie am Griff oder nutze die Pfeile.",
      up: "Nach oben",
      down: "Nach unten",
      aisles: (
        ([Obst & Gemüse], "#5F7851", (([Zwiebeln], [3]), ([Bananen], [6]))),
        ([Backwaren], "#A66A3F", (([Brot], [1]),)),
        ([Milchprodukte], "#54748B", (([Milch], [490 ml]), ([Butter], [250 g]))),
        ([Fleisch & Fisch], "#A35B54", (([Lachsfilets], [2]),)),
        ([Tiefkühl], "#587C9F", (([Erbsen], [500 g]),)),
        ([Vorrat], "#7C617D", (([Mehl], [180 g]), ([Nudeln], [500 g]))),
      ),
    ),
    units: (
      title: "Einheiten, wie du sie brauchst",
      body: [Stelle jedes Rezept zwischen metrischen und US-Einheiten um oder rechne es für Gäste hoch. Romanesco wandelt Cups mit einer eingebauten Tabelle von Zutatengewichten in Gramm um. Für Zutaten, die es nicht kennt, schlägt Apple Intelligence auf deinem iPhone ein Gewicht vor. Nichts Unsicheres wird versteckt: Du kannst es bestätigen, korrigieren oder das Originalmaß behalten.],
      label: "Im Rezept steht",
      result-label: "Romanesco zeigt",
      rows: (
        ([1½ cups Mehl], [180 g Mehl], [Aus der Gewichtstabelle: 120 g pro Cup. Bestätigen, korrigieren oder Cups behalten.]),
        ([1 cup Milch], [240 ml Milch], [Flüssigkeiten werden als Volumen umgerechnet.]),
        ([1 cup Tahini], [Ein Gewicht, vorgeschlagen von Apple Intelligence], [Auf deinem iPhone geschätzt. Bestätigen, korrigieren oder Cups behalten.]),
      ),
    ),
  ),
  migrate: (
    title: "Du kommst von einer anderen Rezepte-App?",
    lead: [Nimm deine Sammlung mit. Exportiere sie aus deiner alten App, öffne die Datei in Romanesco, und Rezepte, Kategorien und Fotos ziehen mit um.],
    sources-label: "Import aus",
    sources: ([Paprika (.paprikarecipes)],),
    points: (
      [Dieselbe Datei zweimal zu importieren erzeugt keine Dubletten, und du erhältst eine Zusammenfassung, was importiert, aktualisiert und übersprungen wurde.],
      [Einzelne Rezepte fügst du aus dem Web oder als reinen Text hinzu. Romanesco liest die Zwischenablage erst, wenn du auf Einfügen tippst, und du prüfst das Rezept vor dem Sichern.],
    ),
  ),
  privacy: (
    title: "Deine Daten gehören dir",
    body: [Deine Rezepte liegen auf deinem iPhone und in deiner eigenen iCloud. Es gibt kein Romanesco-Konto, keine Werbung und kein Tracking, und die App funktioniert ohne Verbindung. Du kannst jederzeit alles in eine einzige Sicherungsdatei exportieren.],
  ),
  closing: (
    title: "Kostenlos. Ohne Werbung. Ohne Abo.",
    body: [Romanesco kostet nichts, weder zum Laden noch zum Benutzen.],
  ),
  footer: (
    tagline: "Romanesco, die kostenlose Rezepte-App für das iPhone.",
    privacy: "Datenschutz",
    imprint: "Impressum",
  ),
)
