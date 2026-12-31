# Qualendar design

This guide covers the Zig edition in `web`, including the public guides.
Use it when building a screen or reviewing a change. A star marks a direction the
owner chose. The details underneath are working decisions. Update them when the
interface changes.

## What should feel familiar

★ Keep Qualendar’s current visual identity.

A household calendar should feel personal, even when someone is fixing a sync
problem. Keep the smiling calendar, hand-drawn illustration, warm cream background,
pink actions, plum ink and slightly offset shadows. In dark mode use warm plum
surfaces and the same pink. Keep the illustration’s paper light and its face dark.

- Use Fredoka for the wordmark and headings. Use Nunito for reading and controls.
  Bundle both fonts locally. A self-hosted page can open without contacting a font service.
- Use the tokens in `web/app.css`. Cards and dialogs have 24 px corners
  (19 px on phones), controls 13 px. Keep the strong ink edge for the sign-in
  panel, dialogs and primary buttons. Ordinary cards sit quietly on the page.
- A calendar owns its color. Repeat it in the navigation dot, lightly tinted title tile and
  a pale selection tint. Keep text legible even when a client picks white or black.
  Pair selection with a check, accessible state or outline. Avatars use stable
  pastels. Reserve red for errors and actions that take something away.
- Follow the device theme. Preserve the hierarchy in forced colors and reduced motion.

## Finding the next action

Start each calendar with its name, access level and counts. Put actions with the
people, invitations, devices or subscriptions they affect. Keep technical setup
steps inside **Setup instructions**. A short explanation of who gains access
belongs next to the action, before anyone creates a public link.

Use one filled action per form or decision. Keep adjacent controls the same height.
Aim for 44 px buttons and 48 px fields. Let rows wrap before hiding names. Keep
the account, calendars and documentation reachable on a small screen.

★ Use Lucide icons.

Import named components from `lucide-preact`. Use 19 px for controls and 23 px
for section headings. Pair unfamiliar icons with a verb. Give icon-only buttons
an accessible name including the target where useful, such as “Remove Alex”.
The calendar mark and illustration are original artwork. The QR code carries data.

★ Keep Close in the top right corner of every dialog.

Keep its position independent of the title length. While saving, the progress
ring takes the same spot. Align Done with the right edge of the dialog content.
Use a rotating Lucide chevron for expandable instructions.

★ Use the shared `Choose` component for dropdowns.

Match the menu to the field width and open above it when space is tight.
Show a checkmark beside the current choice. Support arrow keys, typing and
Escape. Keep save feedback in the field when a choice takes effect immediately.

## Feedback and recovery

- Show a reversible choice immediately. Restore its previous value if saving
  fails. Wait for the server before claiming that a device is disconnected or
  access has changed. Keep the affected control stable while waiting.
- A visible result can be its own acknowledgement. For a quiet change, briefly
  show a check and a short description. Announce it once to screen readers.
  Delay busy indicators by 250 ms so quick actions don’t flash.
- A connection failure is different from a missing calendar. Explain what
  happened, keep the form open and offer a way to retry. Never repeat a write
  automatically. The server may already have accepted it.
- Keep an unfinished new calendar’s name and color in the current tab for that
  account. Escape and Close keep it. Discard, a successful save and sign-out
  clear it. Never save passwords, setup keys, invitation URLs, subscription links
  or QR contents as drafts.
- Tell people what stops working before revocation. Say **Disconnect device**
  or **Block member** on the button. State whether rejoining needs a new invite.
  Keep the least destructive choice easy to reach.

## Motion

★ Include animations.

Use motion to show what changed. Keep it short and local. Use CSS and the
browser’s native controls so no animation library has to load.

| Interaction | Behavior |
| --- | --- |
| Press a button | Settle by 1 px and shrink slightly, then release |
| Switch calendars | Fade in the new content once, keep navigation in place |
| Open a dialog | Rise 8 px and fade in over 180 ms with a soft backdrop |
| Expand setup instructions | Slide the contents open over 180 ms where supported |
| Save or copy | Show a small check without shifting its neighbors |
| Arrive at sign-in | Give the illustrated calendar one gentle tilt |

Move and fade with ease-out. Stop at rest. Avoid looping decoration, staggered
rows and motion on every refresh. With reduced motion, remove movement and
delays in transitions. Keep progress text and results visible.

## Before shipping

Check the sign-in page, a populated calendar, an empty account, a dialog and a
public guide at desktop and phone widths. Try light, dark, forced colors and
reduced motion. Use Tab, Enter, Space and Escape. Check that focus returns to
the opener, or a sensible fallback when it disappears. Try a long calendar
name, a slow save and a failed request. Verify that the text survives and that
no secret enters browser draft storage.

## Administration

People and Calendars share a two-way switch. The selected background slides
in 180 ms. With reduced motion the selection changes immediately. Keep the
counts in place as results are filtered. A clear-search action gets someone
out of an empty result.

Give each person their avatar and each calendar its color. Show the name and
one line of useful context before expansion. A chevron turns as the row opens.
Keep the name and expanded actions inside a single outline with a tinted
header. Align the details with the name, using the full panel width on phones. Use a pencil for renaming, a shield for ownership
and a trash can for deletion. Keep the verb beside the icon, including in the
final confirmation. Show private account details only after expansion.
