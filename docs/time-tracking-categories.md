# Time tracking: categories and capture

## Purpose

Capture quickly enough to use during everyday life, then answer where time goes.
Category describes the main activity. People describe who shared the activity.
Do not make people, groups, or named projects compete with activity categories.

This is Luca's agreed taxonomy, not a universal default for every account.

## Active categories

| Category | Include | Boundary |
| --- | --- | --- |
| Arbeit & Karriere | Job work, applications, interview preparation and interviews | Own projects and deliberate study have their own categories. |
| Eigene Projekte | Building and running personal projects, including Fachschaftskreuzen | Project name stays in the description; project calls/admin stay here. |
| Studium & Lernen | Masterarbeit, study, courses, deliberate learning | Recreational reading belongs to Freizeit & Hobbys. |
| Sport & Bewegung | Gym, Cheer, badminton, walks for movement | Travel to the activity belongs to Unterwegs. |
| Haushalt & Organisation | Cleaning, laundry, shopping, taxes, personal paperwork and appointments | Food preparation belongs to Kochen & Essen. |
| Kochen & Essen | Preparing food and eating | After-meal conversation can be a separate social block if useful, not obligatory. |
| Routine & Körperpflege | Morning/evening routines, getting ready, personal care | Resting and naps belong to Ruhe & Erholung. |
| Unterwegs | Driving, bus, train and travel between activities | A recreational walk is Sport & Bewegung. |
| Gespräche & Zusammensein | Catching up, personal calls, hanging out without another main activity | Work/project calls follow their purpose; don't classify every shared activity as social. |
| Freizeit & Hobbys | Recreational reading, creative pursuits and hobbies | Luca explicitly places gaming under Medien & Scrollen. |
| Medien & Scrollen | Gaming, TV, videos, feeds and browsing | This makes time Luca wants to reduce visible; it is not an objective quality score. |
| Ruhe & Erholung | Rest, naps, deliberately doing nothing | Rest is not automatically wasted time. Overnight sleep already has a separate domain. |

A film with friends remains Medien & Scrollen with those people tagged. Dinner
with friends remains Kochen & Essen with those people tagged. This allows both
activity totals and shared-time questions without inventing a second activity.
No people tagged means unknown, not alone. Category, company and subjective
value are distinct; this change does not add a good/bad rating to every entry.

## Capture contract

- The docked timeline composer and the modal editor both expose Category and
  With directly, with selected names visible and removable.
- Offer a small number of frequent category shortcuts, determined from actual
  timeline usage, plus a searchable full picker. Never make all categories a
  long horizontal strip or silently preselect an activity.
- Category search must not summon the keyboard merely by opening the picker.
- The people picker supports multiple selections and surfaces recently tagged
  people first. Recent means recorded activity, not inferred closeness.
- Cancelling a picker leaves the draft unchanged. Choosing a category or people
  never loses the description, times, or spatial timeline draft.
- Capture lands locally first, with background sync. Omitted people patches
  preserve tags; an explicit empty selection clears them. That distinction must
  survive queue folding, local-ID remapping, reshaping and delete/undo.
- Dark/light themes, narrow screens, text scaling, keyboard insets and accessible
  touch targets remain part of the interaction contract.

## Transition and historical integrity

- Reuse the existing Arbeit category ID and rename it to Arbeit & Karriere.
  Luca explicitly approved the updated label on older entries so the linked
  Arbeit time habit keeps its existing reference and historical progress.
- Introduce the other eleven categories and archive the other nine legacy
  categories without deleting their rows or changing any time-entry records.
- Keep archived categories available for historical labels. Exclude them from
  new-entry choices; the currently selected archived category may remain visible
  when editing an older entry.
- Do not infer people tags from old Annie/Family labels or guess activities from
  Unklar descriptions. Reviewing and reclassifying old history is a separate,
  explicitly approved migration.
- Before applying category metadata changes, save the previous category state.
  Afterward, read back exact IDs, active/archive flags, habit reference and
  time-entry checksum; account for concurrent user writes rather than claiming
  a comparison proves a migration that did not run.
