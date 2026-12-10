# codex (v0.174.0) prompt captures

Started as `codex -a on-request -s read-only "<prompt>"` (the machine's default config ran the command without asking; `-a` accepts only on-request or never here). Scrubbed: paths to /work/demo, the update-available box removed, `<hc from=..>` wrapper removed. No trust-folder screen appeared (folder under a trusted parent), so none captured.

## exec-approval-shell
Text "Would you like to run the following command?", `Environment: local`, `Reason: ...`, `$ <cmd>`, then options:
`› 1. Yes, proceed (y)` / `2. Yes, and don't ask again for commands that start with \`<cmd>\` (p)` / `3. No, and tell Codex what to do differently (esc)`. Footer `Press enter to confirm or esc to cancel`. Keys: up/down moves `›`, enter confirms; letters y, p and esc are shown as hotkeys; digits select at once (3 cancelled: `✗ You canceled the request to run ...`, `■ Conversation interrupted`). After Yes: `✔ You approved codex to run <cmd> this time`.

## patch-approval
Lists `• Added notes.txt (+1 -0)` and the diff, then "Would you like to make the following edits?", `Description: Apply proposed file edits`, `Destination: <path>`, options `1. Yes, proceed (y)` / `2. Yes, and don't ask again for these files (a)` / `3. No, and tell Codex what to do differently (esc)`. Same footer. Key y accepted at once; after it the file was created.

## question-single
Codex's question tool does not take the screen at first: the list is printed as `? <title>` with `• Red` bullets and a `Queued follow-up inputs` strip `? 1 question · 13s / shift+← to answer` while `• Working (..s • esc to interrupt)` shows. Pressing shift+left opens the picker: `› 1. Red / 2. Green / 3. Blue / 4. Other`, footer `enter submit   ^] skip   shift+→ main prompt`. Keys: up/down, enter. After: `↪ Re: <title>` / `  Red`, then the reply.

## question-multi-as-three
No multi-select. Asked for toppings it made three yes/no questions (`Include cheese?`, ham, olives), each `› 1. Yes / 2. No / 3. Other`, footer `enter submit   ^] skip   shift+→ main prompt   shift+← next question` and a `1 of 3` counter. Keys: shift+left opens, down/enter answers each; each answer shows as `↪ Re: ...`.

## question-async (v0.175.0)
The question tool is now `request_user_input_async`: the call (`{"questions":[{"title":..,"options":[..]}]}`) returns `{"accepted":true}` at once and the turn ends (hc: idle). The screen prints `? <title>` with `• <option>` bullets and no picker; shift+← opens nothing. The person answers with a plain reply. The chat shows the question and its options as an agent message.
