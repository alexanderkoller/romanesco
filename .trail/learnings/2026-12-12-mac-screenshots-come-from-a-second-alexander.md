---
title: "Mac screenshots come from a second app instance on its own showcase store, which renders its own window, so no Screen Recording access is needed"
author: Alexander
date: 2026-12-12
branch: main
cost: { minutes: 88, tokens: 708970 }
id: l-72aeff50
scope: repo
status: active
replaces: l-88f39155
src: agent
touches:
  - Sources/RomanescoApp/MacWindowSnapshot.swift
  - README.md
  - Romanesco.xcodeproj/project.pbxproj
  - Showcase/Generator/Sources/ShowcaseGenerator/main.swift
  - Sources/RomanescoApp/MeasurementReviewViews.swift
  - Sources/RomanescoApp/PhotoCookingViews.swift
  - Sources/RomanescoApp/PlanningViews.swift
  - Sources/RomanescoApp/RecipeViews.swift
  - Sources/RomanescoApp/RomanescoApp.swift
  - Sources/RomanescoApp/RomanescoTheme.swift
---

## Decided
Mac screenshots use the showcase library in a separate store, because the user must keep the real library available. Scripts/showcase-mac.sh generates the store with Showcase/Generator, copies it into the sandbox container under Application Support/Romanesco/UITests/showcase, and opens a second instance with `open -n --env ROMANESCO_UI_TEST_STORE_ID=showcase`. A store identifier disables iCloud for that process, so nothing is uploaded. A normal launch still opens the real library.
With `--snapshot planning,recipes,shopping --appearance light,dark`, the app captures its own window (MacSnapshotDriver) and quits, because the user does not want to grant Screen Recording or Accessibility to Claude. The driver only acts when a store identifier is set, so it can never quit or resize the real instance.
- The Mac meal plan is a calendar-style week view because the user picked it over a plain list and a list with thumbnails, comparing real snapshots. It has a weekday/day-number header with today's number in an accent capsule, seven equal columns with full-height hairlines, a photo card per meal, and blank empty days.
- Photos are a Mac-only choice: in a wide window a list leaves half the space empty. The iPhone rejection of planner photos is unaffected.
- The photo height is fixed (84 pt, or 64 pt when columns are narrower than about 125 pt) so cards in neighbouring days line up. Narrow columns also use a smaller title font so words wrap whole instead of hyphenating.
- Moving a meal changes only its own column, so the rule that dragging must not shift the week still holds without needing a fixed empty-row height.
- The Mac planner's Cut/Copy/Paste/Delete are routed through app-level Edit menu commands (MacEditCommands replaces the pasteboard group) instead of onCopyCommand/onPasteCommand. SwiftUI focus did not reliably move to the planner on a card click (the sidebar kept first responder), so ⌘C/⌘V never reached it. The menu buttons forward to the responder chain whenever a text field is editing or the planner's window is not key, so normal text editing keeps working.
- Snapshot runs of Scripts/showcase-mac.sh use the store id "showcase-snapshot". The interactive showcase window keeps "showcase", and the script refuses to replace a store that a running instance is using.
- By default the Mac showcase script rebuilds the handoff app whenever any source or project file is newer than its binary. Its screenshots and showcase window must always show the working tree. A stale handoff build once produced a full set of screenshots with the old recipe layout.
- The Mac recipe page is a single reading column at every width: a full-width photo header, a line of times, the ingredients card, then the directions. The owner rejected a cookbook-style layout with ingredients beside the directions as "too many columns".
- Step numbers sit in small badges (accent number on a wash circle) so they never read as part of the text.
- The ingredients card and the directions fill the recipe pane from the left inset to the right inset, at every window width. The owner treats leaving an empty band on the right as an obvious UI mistake. Don't cap the content width (no 720/760/1240 maxWidth).
- The Mac recipe library draws its own selection in the theme's wash (light green) rather than the system's blue fill, so the row text keeps its normal ink colours. ↑/↓ move the selection; a click selects.
- On the Mac, each recipe section edits in place: hovering a section shows an Edit pill, and the section turns into its editor with Cancel/Done (Esc, ⌘↩). Click the title to rename it. Click a star to rate (the empty stars appear on hover). Photos are edited in a popover from the photo. New recipes are created in place and open with the title ready to type. The owner chose this over click-to-type everywhere, a page-wide edit mode, and an inspector panel.
- Each finished section saves as one change with the revision it started from, so a conflicting edit from the other device fails the save and leaves the typed text open. ⌘Z restores the previous version. iPhone keeps the editor sheet.

## Tried and ruled out
NSView.cacheDisplay draws the sidebar's system selection as a black bar with invisible text, so it is only the fallback. ScreenCaptureKit with SCShareableContent.currentProcess captures the app's own window as composited, with no consent prompt.
- onCopyCommand/onPasteCommand on a .focusable() week view: works only while the view has focus, which clicks didn't reliably give it.
- Putting ingredients beside the directions once the pane was wide enough (at about 680 to 760 pt).
- Keeping the system List selection and switching the secondary text colour on backgroundProminence == .increased: the environment value never reached the custom row, and the grey stayed unreadable on blue.

## Watch out
The script writes `active-store-<RomanescoCloudEnvironment>.json` = {"format":"coreData"} next to the store. Otherwise the first launch would read the saved iCloud route from UserDefaults, which the real library shares, and attach it to the showcase selection.
Don't pass ROMANESCO_UI_TEST_RESET, because it deletes the seeded store and resets the shared real preferences.
SHOWCASE_WEEK_START=YYYY-MM-DD shifts the plan, because the default fills every visible day and hides the empty-day layout.
Snapshots cannot show hover or drag states, because no pointer is involved.
- The whole column, stretched to the viewport height, is the drop target, resolved through the MacPlannerDayFrames preference.
- Snapshot mode can't show hover, drag or right-click; check those by hand.

In the code: PlanningViews.swift macWeek / macCalendarHeader / macCalendarDay / macCalendarCard (Mac only).
- SwiftUI can show a new PlanningView before the old one disappears. Handlers registered in onAppear must only be cleared by the instance that registered them (editOwner token), or the old view's onDisappear wipes them.
- Replacing the showcase store under a running showcase app makes its photos spin forever. That came from the test setup, not from a photo-loading bug.
- A synthetic mouse-down sent to your own window can start AppKit's tracking loop. Post the mouse-up to the queue first (NSApp.postEvent), or the app hangs.
- If the code changed while that build is running, the script refuses and asks you to quit it, rather than showing old code. Passing --app skips the rebuild check.

In the code: Scripts/showcase-mac.sh compares Sources, project.yml and Romanesco.xcodeproj against Build/Products/Release/Romanesco.app/Contents/MacOS/Romanesco using `find -newer`.
- A Stepper reports no text baseline. To line its value up with the "Zutaten" heading, keep the servings text outside the Stepper and give the Stepper an explicit firstTextBaseline alignment guide.

In the code: RecipeViews.swift macDetail, RecipeScalingCard (macOS branch), MacDirectionSteps.
- The showcase script hides the linker warnings about the Ensembles3 binaries' missing module cache. Those xcframeworks were built with -gmodules on the vendor's machine, so this can't be fixed on our side. Every other warning or error still prints, and the full log is kept next to the build.

In the code: RecipeViews.swift macDetail/macMethod; Scripts/showcase-mac.sh build step.
- When the user says the showcase looks old, check for a feature that only exists in the new code before blaming the build. Here the build was current and the fix itself had failed.

In the code: RecipeViews.swift RecipeLibraryView (macOS branch, moveSelection); MacWindowSnapshot.swift has a "listfocus" pose (PLANNER_POSE=listfocus) that clicks the first row before the picture.
- Opening a second section finishes the first; switching to another recipe also finishes the open section.
- ROMANESCO_SNAPSHOT_PLANNER_POSE=edit-<section> shows a section open in snapshots; edit-save really saves through the in-place path and writes the result to notes.txt.

In the code: Sources/RomanescoApp/MacRecipeEditing.swift; RecipeViews.swift RecipeDetailView (commitMacEdit, beginMacEdit, mac*Section), RecipeLibraryView.startNewRecipe.
