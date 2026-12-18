# DESIGN.md — Kinetic Dark Minimal

Gimmy's design system: high density, dark mode, inspired by Linear and precision tools.
The tokens below are implemented in `Gimmy/App/Theme.swift`.

```yaml
name: Kinetic Dark Minimal
description: A high-density, dark-mode design system tailored for gym tracking and workout analytics, inspired by Linear and high-precision developer tools.
version: 1.0.0

theme:
  color_mode: DARK
  font: Inter
  roundness: ROUND_EIGHT
  accent_color: "#5E6AD2"

colors:
  # Base surfaces & Elevation
  surface: "#131315"
  surface-dim: "#0E0E10"
  surface-bright: "#39393B"
  surface-container-lowest: "#0E0E10"
  surface-container-low: "#1C1B1E"
  surface-container: "#222126"
  surface-container-high: "#262529"
  surface-container-highest: "#323135"

  # Borders & Dividers
  border-subtle: "rgba(255, 255, 255, 0.06)"
  border-default: "rgba(255, 255, 255, 0.10)"
  border-strong: "rgba(255, 255, 255, 0.16)"

  # Text & Content Hierarchy
  text-primary: "#F4F4F5"
  text-secondary: "#A1A1AA"
  text-muted: "#71717A"
  text-inverse: "#0E0E10"

  # Brand & Primary Actions (Linear Electric Indigo)
  primary: "#5E6AD2"
  primary-hover: "#4E5AC0"
  primary-container: "rgba(94, 106, 210, 0.15)"
  on-primary: "#FFFFFF"

  # Semantic Workout Set Types
  set-warmup: "#F59E0B"     # Amber / Warm-up
  set-normal: "#71717A"     # Neutral gray / Regular set
  set-dropset: "#A855F7"    # Electric purple / Drop set
  set-restpause: "#14B8A6"  # Teal / Rest-pause (added in the app; not in the original design)
  set-failure: "#EF4444"    # Coral red / Muscle failure

  # Status & Indicators
  status-success: "#22C55E" # Green / Done and streaks
  status-warning: "#F59E0B" # Amber
  status-danger: "#EF4444"  # Red

radii:
  none: "0px"
  xs: "4px"
  sm: "6px"       # Small badges, increment shortcuts (chips)
  md: "8px"       # Secondary buttons, inputs, pills
  lg: "12px"      # Main action buttons, inner cards
  card: "16px"    # Main exercise cards and modals
  full: "9999px"  # Pills, status tags and avatars

spacing:
  2xs: "4px"
  xs: "8px"
  sm: "12px"
  md: "16px"
  lg: "20px"
  xl: "24px"
  2xl: "32px"
  3xl: "48px"

typography:
  font_family: "Inter, -apple-system, BlinkMacSystemFont, 'SF Pro Display', sans-serif"
  numeric_font_family: "'SF Pro Rounded', Inter, sans-serif"

  scales:
    display:      { size: "28px", weight: "700", line_height: "1.2",  tracking: "-0.02em" }
    title_large:  { size: "20px", weight: "700", line_height: "1.3",  tracking: "-0.01em" }
    title_medium: { size: "17px", weight: "600", line_height: "1.35", tracking: "-0.01em" }
    body:         { size: "15px", weight: "400", line_height: "1.4" }
    body_bold:    { size: "15px", weight: "600", line_height: "1.4" }
    caption:      { size: "12px", weight: "500", line_height: "1.3" }
    caption_bold: { size: "10px", weight: "700", line_height: "1.2", tracking: "0.05em", text_transform: "uppercase" }

components:
  card:
    background: "surface"
    border: "border-subtle"
    radius: "card"
    padding: "md"

  primary_button:
    background: "primary"
    text: "on-primary"
    radius: "lg"
    height: "48px"
    font_weight: "600"
    shadow: "0 4px 14px rgba(94, 106, 210, 0.3)"

  secondary_button:
    background: "surface-container-high"
    text: "text-primary"
    border: "border-default"
    radius: "md"
    height: "36px"

  set_badge:
    width: "34px"
    height: "34px"
    radius: "full"
    border_width: "1.5px"
    font_weight: "700"
```


## Implementation notes

The app's UI is in Portuguese; labels on screen are quoted as they appear, with a translation where it helps.

- **Font:** the app uses SF Pro (the system font) instead of Inter, as in the reference components; numbers use SF Pro Rounded.
- **Workout screen:** focus on the current exercise. The exercise with sets still to log stays open; tapping a set opens the edit panel (Quick Entry + set options); the others show as compact cards (empty circle for not started, half circle for in progress, check for done). Tapping a compact card opens that exercise; exercises can be done in any order. When every set of the workout is logged, all exercises close with the check, the last one included; the last set starts no rest, and the Finalizar panel opens on its own (closing it with "Continuar treinando" goes back to the workout). Editing a workout already finalized, or from another day, opens nothing. The open exercise has an up-arrow button at the corner of its title that collapses it: then all stay closed until you tap one.
- **Reordering sets:** touching and holding a set and dragging it over another puts the dragged one in its place; the others keep their order. A set moves together with its drops or mini-sets (only the main set can be dragged), and the target is highlighted in indigo. Holding without dragging still opens the set's menu. The spreadsheet rows don't move: their content does (type, load, reps, notes and rest). A set ending in a drop or rest-pause with no following part has to stay last. The exercise's setup (Rotinas tab) follows the new order when the workout has the same number of sets as the setup, so the next copy comes out the same; an exercise with no configured sets already copies the last workout. In VoiceOver, the "Subir série" (move set up) and "Descer série" (move set down) actions do the same.
- **Plates:** besides kg and lb, an exercise can be measured in plates (the number of plates on the machine's stack). The panel's picker becomes KG | LBS | PLACAS and, in plates, − and + step by 1 and the shortcuts are +1 to +5. In kg volume, each plate counts as 4.5 kg (an estimate: these machines don't show the weight); 1RM, the comparison with last time and records keep working, in plates.
- **Routine integrity:** only one routine per muscle group is in effect on any day. The group is the routine's name, ignoring accents, case and spaces (Braços = bracos). Whenever a routine is saved (created, validity changed, new routine from the workout), the app checks all of them, including ones edited outside the app: when two of the same group overlap, the one that started earlier now ends the day before the other, and the notice says what changed. It doesn't save, and explains why, if the routine being saved would have to be shortened or if both start on the same day (or neither has a start).
- **New routine from the workout:** when finishing today's workout, if it changed from what "Começar treino" (start workout) copies (set type, sets or exercises added, removed or reordered; the load and reps done don't count), the app asks "Montar uma rotina nova?" (build a new routine?). On yes, the current setup ends today and a new version with the same name, matching the workout, takes effect from tomorrow. Sets that already existed in the same position (3, 3.1) keep their rep target; new ones use today's reps. Notes and target rest come from the current setup.
- **Before starting:** the card with "Começar treino" (start workout) has the button at the top and, below it, every exercise in workout order with its set count and each set it will get: the badge with the series number (1, 2, 3.1) in the type's color, the target reps and a line with the type and the same series last time ("última 40×12", "1ª vez" or "sem essa série na última vez"), as on the workout screen.
- **Going up:** each logged set compares its estimated 1RM with the same set (3, 3.1) the last time the exercise was done. A set the exercise didn't have then (a series or part added) counts as going up by its whole estimate: green ↑ badge, "série nova" in its caption, and it adds to the exercise's "Subiu". New warm-ups don't count, and the first time an exercise is done stays "1ª vez".
- **Rep targets:** targets only go up. When a workout is finished, every set (warm-ups aside) that did more reps than its target in the routine, matched by series and part (3, 3.1) and type, makes those reps its new target, written in the routine's reps (column G) without a new routine version; the "Treino finalizado" message lists them ("Metas novas: …"). Doing fewer reps another week never lowers a target. When a workout is copied, each set's reps are also never below what the same set got last time (for workouts not finalized). Exercises whose sets aren't configured copy the last workout. Loads start from last time.
- **Set options:** type (Aquecimento, Normal, Drop, Rest-pause), the "Até a falha" (to failure) mark, repeat the last one, rest, clear and remove sit in the edit panel, below Quick Entry, and also in the long press on each series. For a drop or rest-pause they act on the whole block: "Limpar bloco" (clear block) empties every load, "Remover bloco" (remove block) takes out the set and its parts.
- **Sets:** done sets get a `surface-container-high` background, a badge filled with the type's color and a green check; sets with values filled in but not saved show as "pré-definida" (preset) in indigo. A logged set or block with an edit closed without saving shows "alteração não salva" (unsaved edit) in indigo, still with the saved values. Anything typed and not saved can be undone: "Desfazer" (undo) at the top right of the edit panel puts it back to what the sheet holds, and so does "Desfazer alterações não salvas" in the long press.
- **Até a falha (to failure):** Falha is a mark, not a type: a switch below the types ("Até a falha" on a set, "Última parte até a falha" on a block; not on warm-ups). In the sheet it stays the Falha type, on the set itself or on the last part of the block, since a part in the middle marked Falha would end the series there. Colors follow the series' type: every part of a drop or rest-pause shares its color, the last one too, wherever sets show (workout list, history, the card before starting, the dots and badges in Configurar). Failure only adds the red "ATÉ A FALHA" notice (in Configurar, the red Falha chip and "até a falha" on the last part); badges never turn red.
- **Workout time:** a timer at the top of the workout screen while today's workout is open; it goes away when the workout is finished. The "Pausar" (pause) button stops the count (the time stays still in gray, with "Pausado") and "Continuar" (resume) counts again without the paused time. Logging a set while the timer is paused resumes it.
- **Drop and rest-pause (blocks):** a drop or rest-pause is one block, the set and its parts (3, 3.1, 3.2), everywhere: one line in the workout list (badge in the type's color, "40 kg × 8 + 6 + 4", or each load when they differ, "50×8 → 40×8 kg", and below it the type, the pause, the same block last time and the rest after it; a half circle while only some parts are logged), one panel to log or edit it, and one save. Tapping the block, or any of its parts, opens the panel on it. In the panel, choosing Drop or Rest-pause opens the parts and a pause field (− value +, in 5 s steps); at the top of Quick Entry, a row of buttons (`3 · 3.1 · 3.2 · +`, each with load×reps) picks what the large steppers and shortcuts edit, selected in indigo, and below, the parts show as a large summary to pick, add or take out (a block keeps at least one part; to have none, change the type, which asks "Desfazer o bloco?" first). In rest-pause mini-sets, the rep shortcuts are low (2 to 6). A new drop comes with about 20% less load, rounded to the unit's step, and the same reps; a new mini-set repeats the load. Logging a block for the first time is guided: the main button reads "Feito · próxima: 3.1" (done, next), opens the next part and counts the pause down in a bar above the steppers (indigo, then green with a haptic when it is over); at the last part it reads "Salvar bloco", and "Salvar o bloco agora" under it saves at any point. Saving writes the whole block at once: it adds or deletes part rows so the sheet matches the panel, puts the pause on the set and every part but the last, and starts the rest clock once, after the block, with the exercise's target. The starting pause is the one from the last time the exercise had that type; with no history, 10 s for drop and 15 s for rest-pause.
- **Set panel:** load and reps at full width (56 pt keys, 40 pt numbers), type, drops or rest-pause mini-sets, repeat the last one and rest; the rest bar stays visible in the panel.
- **Setup (*Configurar*):** list of workouts grouped into "Vigentes" (current), "Programados" (scheduled) and "Encerrados" (ended). In a workout: name and validity (optional start and end) and the exercises, which are reordered in "Reordenar" and removed with a swipe. In an exercise: one row per series with the badge, the type menu, the red "Falha" chip (to failure) and − reps +; a drop or rest-pause shows its parts below it, each with − reps +, and how many parts there are (− n +). Rows move and go away as whole series. Plus target rest, unit and notes. The app writes the types of every part (column J). With unsaved changes, the back button becomes "Descartar" (discard) and "Salvar" (save) stays pinned at the bottom.
- **History:** today's workout, while not finished, shows "em andamento" (in progress) in indigo instead of the volume change, which only shows after "Finalizar" (finish).
- **About (*Sobre*):** in the workout screen's ⋯ menu, "Sobre o app" opens a sheet with the app's name and purpose and the installed build: version and build number ("1.0 (build 58)", the build number being the Build IPA run number on GitHub Actions), the short commit and when it was built (São Paulo time), so an update can be checked against the latest build.
- **Exercise notes:** shown on the workout screen, right below last time, with an info icon.
