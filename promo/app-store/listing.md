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

Screenshots: `ios/framed-en/` (iPhone 6.9", 1320 × 2868), used for both
languages. Order and captions: `screenshot-plan.md`.

Support URL and marketing URL (both languages):
https://github.com/alexanderkoller/romanesco

### English (U.S.)

**Promotional text** (≤170)

    Free and open source: keep your family's recipes, plan the week and shop from one shared list. No account, no ads, no subscription.

**Keywords** (≤100, comma-separated, no spaces; words already in name and
subtitle are left out because Apple indexes those anyway)

    recipe,recipes,shopping list,grocery,dinner,weekly,import,scale,servings,metric,grams,cups,household

**Description**

    Romanesco is a complete recipe app for a household that cooks together: your family cookbook, in your hands.

    Cook from any recipe. The photo, ingredients and steps are on one screen. Scale the ingredients for more or fewer people right where you cook, and see the new number of servings and the multiplier.

    Shop in store order. Send the ingredients you need from a recipe to the shopping list. The same ingredient from different recipes is combined, even when one says millilitres and another says cups. Items are grouped by aisle: drag the aisles into the order of your supermarket, and Romanesco remembers where each item belongs.

    Plan the week. Put recipes on the days of the week and see what's coming up. The week can start on Saturday, if that's when you plan and shop.

    Share one collection. Invite the people you cook with, and everyone sees the same recipes, categories, weekly plan and shopping list, through your own iCloud accounts. Or just keep your own devices in sync.

    Cook in your own units. Romanesco converts between US and metric units and turns cups of flour or sugar into grams using a chart of ingredient weights. Where it isn't sure, it says so: you confirm the conversion, correct it, or keep the cups.

    Bring your recipes along. Copy a recipe's web address, tap Paste, and check the recipe and its photo before saving. Plain recipe text works too. Export everything to a single backup file whenever you want.

    Private by design
    No account, no ads, no analytics, no tracking. I never see your data: it stays on your iPhone and in your own iCloud, shared only with the household you invite.

    Open source
    Romanesco is open source under the Apache 2.0 licence. The source code is public, so you can check what the app does with your data and build it yourself: github.com/alexanderkoller/romanesco

    Requires iOS 18 or later. Also available for Mac, with the same collection through iCloud. Sync and sharing use iCloud. Weight suggestions for unfamiliar ingredients use Apple Intelligence on devices that support it.

**What's New** (1.0)

    The first version of Romanesco.

### German

**Werbetext** (≤170)

    Kostenlos und Open Source: die Rezepte deiner Familie, der Wochenplan und eine gemeinsame Einkaufsliste. Kein Konto, keine Werbung, kein Abo.

**Schlüsselwörter** (≤100)

    Rezepte,Kochbuch,Einkaufsliste,Essensplaner,kochen,Abendessen,Import,Portionen,Gramm,Cups,Haushalt

**Beschreibung**

    Romanesco ist eine vollständige Rezept-App für einen Haushalt, der zusammen kocht: dein Familienkochbuch, in deinen Händen.

    Koche nach Rezept. Foto, Zutaten und Zubereitung stehen auf einem Bildschirm. Rechne die Zutaten beim Kochen für mehr oder weniger Personen um und sieh die neue Portionenzahl und den Faktor.

    Kaufe in Ladenreihenfolge ein. Schick die Zutaten, die du brauchst, aus dem Rezept auf die Einkaufsliste. Gleiche Zutaten aus verschiedenen Rezepten werden zusammengefasst, auch wenn das eine Rezept Milliliter und das andere Cups nennt. Die Liste ist nach Abteilungen geordnet: Zieh die Abteilungen in die Reihenfolge deines Supermarkts, und Romanesco merkt sich, wo jeder Artikel hingehört.

    Plane die Woche. Leg Rezepte auf die Wochentage und sieh, was ansteht. Die Woche kann am Samstag beginnen, wenn du dann planst und einkaufst.

    Teile eine Sammlung. Lade die Menschen ein, mit denen du kochst, und alle sehen dieselben Rezepte, Kategorien, denselben Wochenplan und dieselbe Einkaufsliste, über eure eigenen iCloud-Accounts. Oder halte einfach deine eigenen Geräte synchron.

    Koche mit deinen Maßeinheiten. Romanesco rechnet zwischen US- und metrischen Einheiten um und macht aus Cups Mehl oder Zucker Gramm, anhand einer Tabelle mit Zutatengewichten. Wo die App unsicher ist, sagt sie es: Du bestätigst die Umrechnung, korrigierst sie oder behältst die Cups.

    Nimm deine Rezepte mit. Kopiere die Webadresse eines Rezepts, tippe auf Einfügen und prüfe Rezept und Foto, bevor du speicherst. Reiner Rezepttext geht auch. Sichere alles jederzeit in eine einzige Backup-Datei.

    Privat von Grund auf
    Kein Konto, keine Werbung, keine Analyse, kein Tracking. Ich sehe deine Daten nie: Sie bleiben auf deinem iPhone und in deiner eigenen iCloud, geteilt nur mit dem Haushalt, den du einlädst.

    Open Source
    Romanesco ist Open Source unter der Apache-2.0-Lizenz. Der Quellcode ist öffentlich: Du kannst nachsehen, was die App mit deinen Daten macht, und sie selbst bauen. github.com/alexanderkoller/romanesco

    Benötigt iOS 18 oder neuer. Auch für den Mac erhältlich, mit derselben Sammlung über iCloud. Synchronisierung und Teilen laufen über iCloud. Gewichtsvorschläge für unbekannte Zutaten nutzen Apple Intelligence auf Geräten, die das unterstützen.

**Neuerungen** (1.0)

    Die erste Version von Romanesco.

---

## macOS version

Screenshots: `mac/framed-en/` (2880 × 1800, the largest of Apple's four
16:10 Mac sizes), used for both languages. Captions: `mac/captions-en.json`.

Support URL and marketing URL (both languages):
https://github.com/alexanderkoller/romanesco

Promotional text, keywords and What's New are the same as for iOS. The
descriptions differ in the recipe and week paragraphs (the Mac shows the
library beside the recipe and the week as a calendar), in the import
paragraph (no "tap"), in `{where}` and in the requirements line.

### English (U.S.)

**Description**

    Romanesco is a complete recipe app for a household that cooks together: your family cookbook, in your hands.

    Cook from any recipe. Your library and the open recipe sit side by side, with the photo, ingredients and steps in one column. Scale the ingredients for more or fewer people, and see the new number of servings and the multiplier.

    Shop in store order. Send the ingredients you need from a recipe to the shopping list. The same ingredient from different recipes is combined, even when one says millilitres and another says cups. Items are grouped by aisle: put the aisles in the order of your supermarket, and Romanesco remembers where each item belongs.

    Plan the week. See the whole week as a calendar, with a photo for every meal. Drag a meal to another day, or copy and paste it. The week can start on Saturday, if that's when you plan and shop.

    Share one collection. Invite the people you cook with, and everyone sees the same recipes, categories, weekly plan and shopping list, through your own iCloud accounts. Or just keep your own devices in sync.

    Cook in your own units. Romanesco converts between US and metric units and turns cups of flour or sugar into grams using a chart of ingredient weights. Where it isn't sure, it says so: you confirm the conversion, correct it, or keep the cups.

    Bring your recipes along. Paste a recipe's web address and check the recipe and its photo before saving. Plain recipe text works too. Export everything to a single backup file whenever you want.

    Private by design
    No account, no ads, no analytics, no tracking. I never see your data: it stays on your Mac and in your own iCloud, shared only with the household you invite.

    Open source
    Romanesco is open source under the Apache 2.0 licence. The source code is public, so you can check what the app does with your data and build it yourself: github.com/alexanderkoller/romanesco

    Requires macOS 15 or later. Also available for iPhone, with the same collection through iCloud. Sync and sharing use iCloud. Weight suggestions for unfamiliar ingredients use Apple Intelligence on Macs that support it.

### German

**Beschreibung**

    Romanesco ist eine vollständige Rezept-App für einen Haushalt, der zusammen kocht: dein Familienkochbuch, in deinen Händen.

    Koche nach Rezept. Deine Rezepte und das geöffnete Rezept stehen nebeneinander, Foto, Zutaten und Zubereitung in einer Spalte. Rechne die Zutaten für mehr oder weniger Personen um und sieh die neue Portionenzahl und den Faktor.

    Kaufe in Ladenreihenfolge ein. Schick die Zutaten, die du brauchst, aus dem Rezept auf die Einkaufsliste. Gleiche Zutaten aus verschiedenen Rezepten werden zusammengefasst, auch wenn das eine Rezept Milliliter und das andere Cups nennt. Die Liste ist nach Abteilungen geordnet: Bring die Abteilungen in die Reihenfolge deines Supermarkts, und Romanesco merkt sich, wo jeder Artikel hingehört.

    Plane die Woche. Sieh die ganze Woche als Kalender, mit einem Foto zu jeder Mahlzeit. Zieh eine Mahlzeit auf einen anderen Tag, oder kopiere sie und füge sie ein. Die Woche kann am Samstag beginnen, wenn du dann planst und einkaufst.

    Teile eine Sammlung. Lade die Menschen ein, mit denen du kochst, und alle sehen dieselben Rezepte, Kategorien, denselben Wochenplan und dieselbe Einkaufsliste, über eure eigenen iCloud-Accounts. Oder halte einfach deine eigenen Geräte synchron.

    Koche mit deinen Maßeinheiten. Romanesco rechnet zwischen US- und metrischen Einheiten um und macht aus Cups Mehl oder Zucker Gramm, anhand einer Tabelle mit Zutatengewichten. Wo die App unsicher ist, sagt sie es: Du bestätigst die Umrechnung, korrigierst sie oder behältst die Cups.

    Nimm deine Rezepte mit. Füge die Webadresse eines Rezepts ein und prüfe Rezept und Foto, bevor du speicherst. Reiner Rezepttext geht auch. Sichere alles jederzeit in eine einzige Backup-Datei.

    Privat von Grund auf
    Kein Konto, keine Werbung, keine Analyse, kein Tracking. Ich sehe deine Daten nie: Sie bleiben auf deinem Mac und in deiner eigenen iCloud, geteilt nur mit dem Haushalt, den du einlädst.

    Open Source
    Romanesco ist Open Source unter der Apache-2.0-Lizenz. Der Quellcode ist öffentlich: Du kannst nachsehen, was die App mit deinen Daten macht, und sie selbst bauen. github.com/alexanderkoller/romanesco

    Benötigt macOS 15 oder neuer. Auch für das iPhone erhältlich, mit derselben Sammlung über iCloud. Synchronisierung und Teilen laufen über iCloud. Gewichtsvorschläge für unbekannte Zutaten nutzen Apple Intelligence auf Macs, die das unterstützen.
