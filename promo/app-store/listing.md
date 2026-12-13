# App Store listing: Romanesco for iPhone and Mac

Drafts for App Store Connect, following
`~/Documents/workspace/app-store-style/README.md` (voice, structure, approved
privacy and open-source paragraphs). Two localizations: **English (U.S.)** as
primary language and **German**. Character counts were checked against Apple's
limits; recount after editing.

## How the record is organized

iPhone and Mac use the same bundle ID (`de.akoller.romanesco`), so they are one
App Store Connect app with two platforms: one purchase covers both (universal
purchase).

- **Shared by both platforms** (App Information, per language): name,
  subtitle, privacy policy URL, category, age rating, privacy label.
- **Separate per platform** (the iOS and the macOS version, per language):
  promotional text, description, keywords, support and marketing URL,
  screenshots, What's New.

The descriptions follow the README's emphasis and order: the tagline, then
"free recipe app" with what it does, then the household first. Each section
starts with the README's heading on a line of its own, because the store shows
plain text only (no bold or headings, only line breaks).

Things the text deliberately leaves out:
- **Paprika** by name (Apple's metadata rules don't allow other apps' names;
  the README can say it, the store page can't). Paprika import is still in the
  app, under Settings.
- **Web import**: no screenshot for it, but the app really does it, so the
  descriptions keep it.

---

## Shared: App Information

| Field | English (U.S.) | German |
|---|---|---|
| Name (30) | Romanesco | Romanesco |
| Subtitle (30) | Family cookbook & meal planner (30) | Familienkochbuch & Wochenplan (29) |
| Privacy policy URL | https://github.com/alexanderkoller/romanesco/blob/main/LEGAL.md#privacy-notice | same |

| Field | Value |
|---|---|
| Primary category | Food & Drink |
| Secondary category | Lifestyle (optional) |
| Price | Free, no in-app purchases |
| App privacy label | Data Not Collected |
| Age rating | 4+ (no objectionable content; web import opens no browser) |
| Copyright | 2026 Alexander Koller |

The support and privacy URLs only work once the repository is public.

---

## iOS version

Screenshots: `ios/framed-en/` (English) and `ios/framed-de/` (German captions
over the same captures), iPhone 6.9", 1320 × 2868. Order and captions:
`screenshot-plan.md`.

Support URL and marketing URL (both languages):
https://github.com/alexanderkoller/romanesco

### English (U.S.)

**Promotional text** (≤170)

    Your family cookbook, in your hands: manage recipes, import them from the Internet, plan your week and shop from one shared list. No ads, no subscription, no account.

**Keywords** (≤100, comma-separated, no spaces; words already in name and
subtitle are left out because Apple indexes those anyway)

    recipe,recipes,shopping list,grocery,dinner,weekly,import,scale,servings,metric,grams,cups,household

**Description**

    Your family cookbook, in your hands. Romanesco is a free recipe app: manage your recipes, import them from the Internet, plan your week, and shop from one shared list.

    No ads, no subscription, no account. Open source.

    One collection for the whole household
    Invite the people you cook with, and everyone sees the same recipes, categories, weekly plan and shopping list. Your iPhones and Macs synchronize through your own iCloud accounts. Romanesco doesn't run a server of its own and never asks you to sign up for anything. You can also just sync your own devices, without inviting anyone.

    Recipes that are easy to find and cook
    Search by title, filter by category, sort the library and rate what you like. In a recipe, scale the ingredients for more or fewer people right where you cook, and see both the new number of servings and the multiplier. Your recipes are on your iPhone, so all of this works without an Internet connection.

    Units that match your kitchen
    Romanesco automatically converts between metric and US units. It turns cups of dry ingredients into grams with a built-in chart of ingredient weights, and liquids into millilitres. For ingredients it doesn't know, Apple Intelligence suggests a weight if your iPhone supports it, or you enter the conversion yourself. Nothing uncertain is hidden: you confirm it, correct it or keep the original measure, and Romanesco remembers your choice.

    A weekly plan
    Put recipes on the days of the week and see what's coming up. The week can start on Saturday if that's when you plan and shop.

    A shopping list that makes shopping quick
    Send ingredients from any recipe to the list. The same ingredient from different recipes is combined, even when one recipe says millilitres and another says cups. Add your own items whenever you like. Items are grouped by aisle. Drag the aisles into the order of your own supermarket, and the list follows, so you cross the shop once. Move an item to another aisle and Romanesco remembers it for next time.

    Bring your recipes with you
    Copy a recipe's web address, tap Paste, and Romanesco reads the recipe, photo included, for you to review before saving. Plain recipe text works too. Export everything to a single backup file whenever you want.

    Private by design
    No account, no ads, no analytics, no tracking. I never see your data: it stays on your iPhone and in your own iCloud, shared only with the household you invite.

    Open source
    Romanesco is open source under the Apache 2.0 licence. The source code is public, so you can check what the app does with your data and build it yourself: github.com/alexanderkoller/romanesco

    Requires iOS 18 or later. Also available for Mac.

**What's New** (1.0)

    The first version of Romanesco.

### German

**Werbetext** (≤170)

    Dein Familienkochbuch, in deinen Händen: Rezepte verwalten und importieren, die Woche planen, gemeinsam einkaufen. Keine Werbung, kein Abo, kein Konto.

**Schlüsselwörter** (≤100)

    Rezepte,Kochbuch,Einkaufsliste,Essensplaner,kochen,Abendessen,Import,Portionen,Gramm,Cups,Haushalt

**Beschreibung**

    Das gemeinsame Kochbuch für deine Familie, in deinen Händen. Romanesco ist eine kostenlose Rezept-App: Verwalte deine Rezepte, importiere sie aus dem Internet, plane deine Woche und kauf mit einer gemeinsamen Einkaufsliste ein.

    Keine Werbung, kein Abo, kein Konto. Open Source.

    Eine Sammlung für den ganzen Haushalt
    Lade die Menschen ein, mit denen du kochst, und alle sehen dieselben Rezepte, Kategorien, denselben Wochenplan und dieselbe Einkaufsliste. Eure iPhones und Macs synchronisieren sich über eure eigenen iCloud-Accounts. Romanesco betreibt keinen eigenen Server und verlangt nie, dass du dich irgendwo anmeldest. Du kannst auch nur deine eigenen Geräte synchron halten, ohne jemanden einzuladen.

    Rezepte, die du schnell findest und leicht nachkochst
    Suche nach Titel, filtere nach Kategorie, sortiere deine Rezepte und bewerte, was dir schmeckt. Rechne im Rezept die Zutaten beim Kochen für mehr oder weniger Personen um und sieh die neue Portionenzahl und den Faktor. Deine Rezepte liegen auf deinem iPhone, deshalb geht all das auch ohne Internetverbindung.

    Maßeinheiten, die zu deiner Küche passen
    Romanesco rechnet automatisch zwischen metrischen und US-Einheiten um. Cups trockener Zutaten werden anhand einer eingebauten Tabelle zu Gramm, Flüssigkeiten zu Millilitern. Für Zutaten, die die App nicht kennt, schlägt Apple Intelligence ein Gewicht vor, wenn dein iPhone das unterstützt; oder du gibst die Umrechnung selbst ein. Die App verbirgt Unsicherheiten nicht: Du bestätigst die Umrechnung, korrigierst sie oder behältst das ursprüngliche Maß, und Romanesco merkt sich deine Entscheidung.

    Ein Wochenplan
    Trage Rezepte auf die einzelnen Wochentage ein und behalte den Überblick über den Wochenplan.
    Die Woche kann am Samstag beginnen, wenn du dann planst und einkaufst.

    Eine Einkaufsliste, mit der Einkaufen schnell geht
    Trage Zutaten aus jedem Rezept in die Einkaufsliste ein. Gleiche Zutaten aus verschiedenen Rezepten werden zusammengefasst, auch wenn das eine Rezept Milliliter und das andere Cups nennt. Du kannst jederzeit Artikel von Hand hinzufügen.

    Die Liste ist nach den Abteilungen deines Supermarkts geordnet. Du kannst die Abteilungen so anordnen, wie sie in deinem Supermarkt kommen - so musst du beim Einkaufen einfach nur von oben nach unten durchgehen. Verschiebe einen Artikel in eine andere Abteilung, und Romanesco merkt sich das fürs nächste Mal.

    Nimm deine Rezepte mit
    Kopiere die Webadresse eines Rezepts, tippe auf Einfügen, und Romanesco liest das Rezept samt Foto ein. Reiner Rezepttext geht auch. Du kannst jederzeit deine Rezepte in eine Backup-Datei exportieren.

    Deine Rezepte gehören dir
    Kein Konto, keine Werbung, keine Analyse, kein Tracking. Ich sehe deine Daten nie: Sie bleiben auf deinem iPhone und in deiner eigenen iCloud, geteilt nur mit dem Haushalt, den du einlädst.

    Open Source
    Romanesco ist Open Source unter der Apache-2.0-Lizenz. Der Quellcode ist öffentlich: Du kannst nachsehen, was die App mit deinen Daten macht, und sie selbst kompilieren. github.com/alexanderkoller/romanesco

    Benötigt iOS 18 oder neuer. Auch für den Mac erhältlich.

**Neuerungen** (1.0)

    Die erste Version von Romanesco.

---

## macOS version

Screenshots: `mac/framed-en/` (English) and `mac/framed-de/` (German captions
over the same captures), 2880 × 1800, the largest of Apple's four 16:10 Mac
sizes. Captions: `mac/captions-en.json` and `mac/captions-de.json`.

Support URL and marketing URL (both languages):
https://github.com/alexanderkoller/romanesco

Promotional text, keywords and What's New are the same as for iOS. The
descriptions differ in the recipe, week and shopping paragraphs (the Mac shows
the library beside the recipe and the week as a calendar, and aisles are
reordered from a menu rather than dragged), in the import paragraph (no
"tap"), in the device names and in the requirements line.

### English (U.S.)

**Description**

    Your family cookbook, in your hands. Romanesco is a free recipe app: manage your recipes, import them from the Internet, plan your week, and shop from one shared list.

    No ads, no subscription, no account. Open source.

    One collection for the whole household
    Invite the people you cook with, and everyone sees the same recipes, categories, weekly plan and shopping list. Your iPhones and Macs synchronize through your own iCloud accounts. Romanesco doesn't run a server of its own and never asks you to sign up for anything. You can also just sync your own devices, without inviting anyone.

    Recipes that are easy to find and cook
    Search by title, filter by category, sort the library and rate what you like. In a recipe, scale the ingredients for more or fewer people right where you cook, and see both the new number of servings and the multiplier. Your recipes are on your Mac, so all of this works without an Internet connection.

    Units that match your kitchen
    Romanesco automatically converts between metric and US units. It turns cups of dry ingredients into grams with a built-in chart of ingredient weights, and liquids into millilitres. For ingredients it doesn't know, Apple Intelligence suggests a weight if your Mac supports it, or you enter the conversion yourself. Nothing uncertain is hidden: you confirm it, correct it or keep the original measure, and Romanesco remembers your choice.

    A weekly plan
    Put recipes on the days of the week and see what's coming up. The week can start on Saturday if that's when you plan and shop.

    A shopping list that makes shopping quick
    Send ingredients from any recipe to the list. The same ingredient from different recipes is combined, even when one recipe says millilitres and another says cups. Add your own items whenever you like. Items are grouped by aisle. Drag the aisles into the order of your own supermarket, and the list follows, so you cross the shop once. Move an item to another aisle and Romanesco remembers it for next time.

    Bring your recipes with you
    Copy a recipe's web address, click Paste, and Romanesco reads the recipe, photo included, for you to review before saving. Plain recipe text works too. Export everything to a single backup file whenever you want.

    Private by design
    No account, no ads, no analytics, no tracking. I never see your data: it stays on your Mac and in your own iCloud, shared only with the household you invite.

    Open source
    Romanesco is open source under the Apache 2.0 licence. The source code is public, so you can check what the app does with your data and build it yourself: github.com/alexanderkoller/romanesco

    Requires macOS 15 or later. Also available for iPhone.


### German

**Beschreibung**


    Das gemeinsame Kochbuch für deine Familie, in deinen Händen. Romanesco ist eine kostenlose Rezept-App: Verwalte deine Rezepte, importiere sie aus dem Internet, plane deine Woche und kauf mit einer gemeinsamen Einkaufsliste ein.

    Keine Werbung, kein Abo, kein Konto. Open Source.

    Eine Sammlung für den ganzen Haushalt
    Lade die Menschen ein, mit denen du kochst, und alle sehen dieselben Rezepte, Kategorien, denselben Wochenplan und dieselbe Einkaufsliste. Eure iPhones und Macs synchronisieren sich über eure eigenen iCloud-Accounts. Romanesco betreibt keinen eigenen Server und verlangt nie, dass du dich irgendwo anmeldest. Du kannst auch nur deine eigenen Geräte synchron halten, ohne jemanden einzuladen.

    Rezepte, die du schnell findest und leicht nachkochst
    Suche nach Titel, filtere nach Kategorie, sortiere deine Rezepte und bewerte, was dir schmeckt. Rechne im Rezept die Zutaten beim Kochen für mehr oder weniger Personen um und sieh die neue Portionenzahl und den Faktor. Deine Rezepte liegen auf deinem Mac, deshalb geht all das auch ohne Internetverbindung.

    Maßeinheiten, die zu deiner Küche passen
    Romanesco rechnet automatisch zwischen metrischen und US-Einheiten um. Cups trockener Zutaten werden anhand einer eingebauten Tabelle zu Gramm, Flüssigkeiten zu Millilitern. Für Zutaten, die die App nicht kennt, schlägt Apple Intelligence ein Gewicht vor, wenn dein Mac das unterstützt; oder du gibst die Umrechnung selbst ein. Die App verbirgt Unsicherheiten nicht: Du bestätigst die Umrechnung, korrigierst sie oder behältst das ursprüngliche Maß, und Romanesco merkt sich deine Entscheidung.

    Ein Wochenplan
    Trage Rezepte auf die einzelnen Wochentage ein und behalte den Überblick über den Wochenplan.
    Die Woche kann am Samstag beginnen, wenn du dann planst und einkaufst.

    Eine Einkaufsliste, mit der Einkaufen schnell geht
    Trage Zutaten aus jedem Rezept in die Einkaufsliste ein. Gleiche Zutaten aus verschiedenen Rezepten werden zusammengefasst, auch wenn das eine Rezept Milliliter und das andere Cups nennt. Du kannst jederzeit Artikel von Hand hinzufügen.

    Die Liste ist nach den Abteilungen deines Supermarkts geordnet. Du kannst die Abteilungen so anordnen, wie sie in deinem Supermarkt kommen - so musst du beim Einkaufen einfach nur von oben nach unten durchgehen. Verschiebe einen Artikel in eine andere Abteilung, und Romanesco merkt sich das fürs nächste Mal.

    Nimm deine Rezepte mit
    Kopiere die Webadresse eines Rezepts, klicke auf Einfügen, und Romanesco liest das Rezept samt Foto ein. Reiner Rezepttext geht auch. Du kannst jederzeit deine Rezepte in eine Backup-Datei exportieren.

    Privat von Grund auf
    Kein Konto, keine Werbung, keine Analyse, kein Tracking. Ich sehe deine Daten nie: Sie bleiben auf deinem Mac und in deiner eigenen iCloud, geteilt nur mit dem Haushalt, den du einlädst.

    Open Source
    Romanesco ist Open Source unter der Apache-2.0-Lizenz. Der Quellcode ist öffentlich: Du kannst nachsehen, was die App mit deinen Daten macht, und sie selbst kompilieren. github.com/alexanderkoller/romanesco

    Benötigt macOS 15 oder neuer. Auch fürs iPhone erhältlich.
