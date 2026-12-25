# Dictator

Hold **Fn**, speak, and release to insert text at the cursor. Dictator is a menu bar app for Apple silicon Macs. Speech recognition, punctuation, email formatting and personal vocabulary run locally. After setup, you can dictate offline without an account or API key.

**Version 2.2.0** · [Install](#install-on-a-mac) · [First dictation](#start-dictating) · [Voice commands](#speaking-and-editing) · [Privacy](#audio-privacy-and-recovery) · [Troubleshooting](#troubleshooting)

## Install on a Mac

Choose **Apple menu → About This Mac**. You need an **Apple M-series chip**, **macOS 15 or later**, and Apple's developer tools with **Swift 6.2 or later**. Intel Macs are unsupported. You'll also need a microphone, permission to install in Applications, and an internet connection for setup. Allow several GB of free space for the tools, build and approximately 900 MB of speech models.

### 1. Prepare the Mac

Open **Terminal** using Spotlight. Run the following command if you don't already have Apple's Command Line Tools or Xcode installed.

```sh
xcode-select --install
```

Finish the Apple installer before continuing. If the tools are already installed, continue with the version check.

```sh
swift --version
```

If the Swift version is below 6.2, update the Command Line Tools or Xcode. You may need to update macOS to get a compatible toolchain.

### 2. Download and install Dictator

[Download the source ZIP](https://github.com/willhatfield/dictator/archive/refs/heads/main.zip) or choose **Code → Download ZIP**. Double-click the ZIP if your browser hasn't expanded it.

For the default Downloads location, paste this command into Terminal.

```sh
cd "$HOME/Downloads/dictator-main" && bash install.sh
```

If the folder has a different name or location, type `cd` followed by a space, drag the extracted folder into Terminal and press Return. Then run `bash install.sh`.

<details>
<summary>Alternative for developers using Git</summary>

Run these commands instead of downloading the ZIP.

```sh
git clone https://github.com/willhatfield/dictator.git
cd dictator
bash install.sh
```

</details>

Keep Terminal open until you see **Installed /Applications/Dictator.app**. The installer downloads and verifies the speech files, builds and signs the app on your Mac, then launches it. Dictator appears in the menu bar. Keep the source folder for updates and removal. The standard installation uses built-in spelling rules. [Optional model setup](#optional-spelling-model) is available for developers.

## Start dictating

1. Open **Dictator** in Applications or choose **General** from its menu bar icon. Click **Enable Microphone** and allow access, then click **Enable Accessibility**. If macOS still shows the previous build as enabled, remove that entry in **System Settings → Privacy & Security → Accessibility** and add `/Applications/Dictator.app`. Return to Dictator and use **Recheck permissions** if needed. If the shortcut is still blocked, check Input Monitoring and relaunch.
2. In **System Settings → Keyboard**, set the Globe key to **Do Nothing**. Choose a [Dictation shortcut](https://support.apple.com/en-gb/guide/mac-help/mh40584/mac) other than pressing Fn twice. Check both options after changing either.
3. Select an available input in **Microphone** and wait for **Ready**. Open a new note in Notes, click in the body, hold **Fn** and say “This is my first test.” Release the key. The text should appear at the cursor. You can now try the same in an email or a browser text box. Dictator never submits the text.

| Default | Action |
| --- | --- |
| Hold Fn or Control–Option–Space | Record while held |
| Double-tap either shortcut | Hands-free recording. Tap once more to finish |
| Control–Option–H | Toggle hands-free |
| Escape | Cancel recording or pending processing |
| Option–Shift–V | Reinsert the latest retained transcript at the current focus |
| Control–Option–Z | Undo the most recent verifiable Dictator insertion or edit |

**Shortcuts** lets you choose alternative chords and disable Fn. The mic begins opening on the first press. A single tap shorter than 170 ms is discarded. A second press within 320 ms locks recording. Fn combinations cancel provisional capture. The overlay shows startup, listening, level, hands-free status, processing or an error. Closing settings keeps the app running. **Pause dictation** suspends shortcuts and capture. **Quit Dictator** also stops the helper. Launch at login defaults to on.

## Writing and profiles

**Intelligent** is the default. It removes obvious false starts, fillers and mistakes, applies your vocabulary, and groups ideas using sentence boundaries, timing, topic changes and word similarities available on the Mac. A thinking pause alone need not start a new paragraph. Recognizable lists get bullets or numbers. Headings use words you spoke. **Clean** keeps the structure simple. **Verbatim** keeps the recognizer’s words and punctuation. Enabled standalone commands still work.

- **General** controls sentence spacing, spoken commands, email formatting and output. Choose Automatic, Plain text, Mathematical Unicode, LaTeX or Programming.
- **Writing** sets cleanup strength and lets you turn off intelligent paragraph and section formatting. Use **Try your settings** for a private text preview with the same processing as dictation. The preview never writes to History.
- **Style instructions** accepts a bounded set of preferences. Try “Keep paragraphs short”, “Use British spelling”, “Use LaTeX for equations”, “Avoid em dashes”, “Use numbered lists” or “Spell data base as database”. The editor shows the interpretation and flags unsupported clauses. These controls do not run an open-ended chatbot or execute instructions.
- **Profiles** lets you edit the defaults for messaging, email, AI chat, code, terminal and documents. Create your own, assign an application and choose the fallback. Explicit assignments take priority. To disable all cleanup in one app, choose Verbatim, disable spoken commands and turn off spacing for that profile. Turn off **Detect apps, websites and fields automatically** to use your assignments and fallback. With detection on, a reliable field label takes priority over the recognized website, then the app. The same browser can switch from a mail composer to an AI prompt. Subject lines stay on one line. **Last destination** shows the classification. Some editors expose few clues.
- **Use nearby text** is off by default. In supported editors it uses at most 384 UTF-16 units before the caret, 160 after it and 256 selected. It can match distinctive names, identifiers and filenames, adjust case and punctuation in a sentence, and restore a selection after a replacement. The surrounding passage stays in memory. Secure fields and terminals are excluded.

Say “Dear members of the hiring committee, I am writing to apply. Thanks again for your help, Will. P.S. I will be here next week.” The resulting email has this layout.

~~~text
Dear Members of the Hiring Committee,

I am writing to apply.

Thanks again for your help,
Will

P.S. I will be here next week.
~~~

Dictator recognizes group greetings, academic titles, several recipients, formal salutations and conversational openings. Try “Good afternoon everyone”, “Hey Mia and Alex” or “To whom it may concern”. Closings can include “Many thanks”, “Kind regards” or “Have a good rest of your week”. Distinct requests can begin a new paragraph even when speech recognition missed a full stop. In recognized mail bodies, a separate greeting can leave a blank line. A later sign-off can start its own paragraph when the editor exposes a caret at the end. Dictator does not invent a sender name. The Messaging profile favors short replies.

Try “Schedule a meeting with John on Wednesday at 3 PM actually Thursday at 4 PM and make sure Sarah is invited.” Dictator keeps Thursday, the new time and the invitees. A plain “I actually liked it” keeps the emphasis. Say “First download the application second create an account third verify your email and finally log in” for numbered steps. A casual “I bought milk, eggs, and bread” stays prose.

## Speaking and editing

| Say | Effect |
| --- | --- |
| “Let’s meet at five, actually six” | “Let’s meet at six.” |
| “What is the derivative of x squared” | “What is the derivative of x²?” |
| “Comma”, “period”, “question mark”, “open quote”, “close quote” | Punctuation |
| “New paragraph”, “new line”, “bullet point” | Explicit breaks or a list marker |
| “Scratch that” or “delete that” | Retract the last verified insertion. Inside a take, retract the preceding complete sentence |
| “Delete the last sentence” | Remove one sentence from the recent take or verified selection |
| “Replace Monday with Tuesday” | Replace one unique match |
| “Change the previous paragraph to …” | Replace the last paragraph of the verified span |
| “Continue” | Reopen the previous sentence for another take |
| “Undo that” | Reverse the most recent verified insertion or edit |
| “Literal text delete that” | Insert the phrase itself |

Speak an edit as a separate take. In AI chat and code, use “command, replace Monday with Tuesday” or “command, continue” to distinguish ambiguous requests from your prompt. Destructive edits require a matching field, window, caret and exact text. Recent edits expire in 60 seconds. Selection edits require nearby text. If the previous selection was unavailable, use the host editor’s Undo. Dictator never sends the host’s Undo shortcut. In a Chromium editor that ignores direct replacement, it can send a single targeted Delete only for a fully selected and rechecked Dictator insertion. After “scratch that”, “undo that” can restore the removed take in an empty field or after a still-verifiable earlier take. It refuses if the preceding text changed or its verification expired.

**Dictionary** stores your preferred spellings, aliases and pronunciation mappings. These take priority over inferred spellings. **Personalization** replaces Corrections. Compatible earlier entries migrate locally. Anything that cannot be migrated remains available under **Earlier corrections**.

**Snippets** maps an entire spoken phrase such as “insert my signature” to the text you supply, preserving blank lines. Add a replacement for shorter phrases inside sentences. Review suggestions from repeated phrases in retained history. Snippets never submit a message.

## Personalization

Use **Intelligent** for personalization. The initial settings enable edit learning and background review on a fresh installation. An older opt-out is respected. The app adapts how it cleans recognized text. Speech model weights stay unchanged.

- **Overview** shows completed reviews, potential issues, observable corrections, common terms, rule use and recent activity. The seven-day chart counts supported editing sessions and the ones with a qualifying change. Broader time windows let you compare trends. Silence after insertion supplies no positive evidence about correctness.
- **Rules** lets you inspect the original and preferred wording, subject, style, confidence, evidence, conflicting edits and last use. Add, approve, edit, disable or delete a rule. Choose **Mark incorrect and disable** for an unwanted automatic replacement. **Undo** reverses the latest reversible rule decision in this session. It leaves your existing text alone.
- **Controls** separates **Learn from my corrections** and **Review completed dictations**. Switching off a source suspends its automatic rules. Choose Low power, Balanced or Prompt. The reviewer yields to recording. **Exclude an app** stops personal rules, review and correction observation there. Your explicit dictionary remains available.
- **Check uncertain spellings with Qwen** allows one local comparison between two literal alternatives for a limited set of uncertain spellings. When the check ran on a test recording, it added 17–19 ms at the median across two runs. Switch it off for the fastest path. Established preferences continue to work.
- **Import rules** brings in short preferences for your approval. **Export rules** includes literal terms and their scope. Treat the file as private. The reset choices clear inferred vocabulary, background learning or both. Manually added or approved entries stay until you delete them. A reset cannot be undone.

To teach a name, move the caret back into the verified insertion within 25 seconds, correct the spelling and let it settle for about 1.2 seconds. Two consistent edits can establish a name. A clear letter join can qualify after one. Ambiguous changes need more evidence. Reversing an automatic spelling in a uniquely attributable span can turn it off. Long rewrites and continued typing at the end are ignored. The feature needs a supported editor that exposes exact ranges and edit notifications.

Post-dictation review compares the recognized and delivered versions, timing and confidence cues, and applicable guidance. It can learn technical initials, time revisions, list and paragraph cues, repetition and casual punctuation without an edit. Short proposed changes pass examples and counterexamples before becoming eligible. Pending trials can be skipped because of scope, conflicting evidence, an unloaded model or a deadline. A rule that repeatedly does nothing can retire.

## Audio, privacy and recovery

- **Microphone** can follow the system input or pin one. Automatic fallback when a preferred device disconnects is optional. **Balanced** can recover low-volume speech automatically with the local voice detector. **Quiet speech** raises gain and sensitivity. **Noisy room** is more selective. If a short command is missed, try Quiet speech or turn off the voice filter. The microphone stays off between recordings. An in-memory buffer preserves up to 240 ms before detected speech from audio collected after the press. Speech before the device starts is unrecoverable.
- Thinking pauses do not finish a take. Long takes can commit recognized sections around three minutes. A two-hour safety limit applies. Live text, feedback sounds and temporary volume reduction are optional and off by default.
- Retry is available for interrupted recordings by default, or optionally for the latest recording. Retained audio expires in two minutes in memory. Older committed sections of long takes survive as text only. **Retry recognition** previews the result. **Resume on next press** appends speech after you return to the original application. Audio is never saved to disk. Pause, sleep and quit clear pending recovery.
- On **chatgpt.com**, click into the prompt, hold Fn, then release to insert. The editor can be empty or contain formatted text. Dictator waits for the browser to identify the box while you speak. If you change tabs or the browser cannot identify the box, return to the intended field and use **Reinsert** (Option–Shift–V by default). Dictator never submits the prompt.
- In **Codex** and similar editors, click the composer first. Dictator pins the app, window and focused control when available. It uses direct Accessibility replacement or a targeted paste. Some editors expose only a window, cannot confirm delivery, or do not support safe edits. A focus change blocks delivery. Check the destination before reinserting. Dictator never steals focus back. A “sent” result means a write or paste was dispatched. “Verified” requires a matching text range and caret in the original field. If a web editor exposes too little information, a missing confirmation never triggers a second paste.
- Ordinary clipboard representations are restored about 240 ms after paste unless you copied something else. If safe automatic insertion is unavailable, the optional fallback offers text for manual paste for 45 seconds. Protected clipboard items are left alone. Recognized credential fields and Secure Input are blocked. Custom fields may hide their identity. Avoid dictating secrets.
- **History → gear** controls Off, 1, 7, 14 or 30 days of retention, raw text, uncertainty highlighting and per-app tracking. Default retention is 30 days. Raw saving is off. The latest retained take can be compared in memory. Review and reprocess when raw text is available. Turning History off removes transcripts and disables reinsert. Text-free totals and approved terms are separate. Disabling app tracking removes application identifiers and merges timing totals.
- **Personalization** stores short rules and totals separately in `~/Library/Application Support/Dictator/Personalization/Rules.json`. History deletion leaves those preferences intact. Pending review text lives in a bounded memory queue for up to a minute. The activity log has categories and counts. Dictator does not record unrelated keys or read an entire document for correction learning. It skips sensitive inputs, code, terminals, searches, address fields, excluded applications and unverified insertions. Recognition of sensitive content has limits. Use exclusions for confidential applications.
- **Statistics** shows activity, speed, model memory and timings. Estimated time saved is typing time at the configured speed (60 WPM initially) minus recording time, floored at zero. Local SQLite data and settings remain in `~/Library/Application Support/Dictator/`. They have no additional app-level encryption. Backups and clipboard managers have separate policies.

## Troubleshooting

| Symptom | What to try |
| --- | --- |
| Git asks for credentials | Download the public ZIP from the repository page or use the HTTPS clone command above. |
| Terminal says the folder doesn't exist | Extract the ZIP, then drag the extracted folder into Terminal after typing `cd `. |
| The script says it needs an Apple silicon Mac | Check About This Mac. On an M-series Mac, run Terminal without Rosetta. |
| Model download or checksum failed | Check connectivity to GitHub and Hugging Face, then rerun `bash install.sh`. Verified model files can be reused. |
| Cannot write to Applications | Ask the Mac's administrator to allow installation in Applications. Run the installer from your own account so the models go into your Library. |
| The globe key switches inputs or opens emoji | Try **Control–Option–Space**. Check the Globe and Dictation shortcuts in Keyboard settings. |
| The microphone icon shows a plus after an update | Open **Dictator → General**. Restore any missing permissions and click **Recheck permissions** once. Local signing can require fresh access after a rebuild. |
| Recording works but text doesn't appear | Check Accessibility access and try Notes. In a browser, click inside the intended box and keep that tab active. Check for text before using **Option–Shift–V** to avoid duplicates. Protected fields are blocked. |

## Moving from an earlier local build

The public version uses a separate app and data folder. Quit the old app and turn off its launch-at-login setting before using this build so only one app listens for Fn. To keep your local data, quit both apps and back up both support folders first. Before the first install, copy your previous support folder to `~/Library/Application Support/Dictator/` only if that destination does not yet exist. Leave the original folder intact. The installer checks existing model files and downloads any missing ones. Grant access to the new app when prompted.

## Update or uninstall

- **Update** by downloading the latest ZIP and running `bash install.sh` from its extracted folder. For a Git clone, first run `git pull --ff-only` from the project folder. Finish any active recording before updating.
- **Reopen** Dictator from Applications or run `bash launch.sh`.
- **Remove the app** with `bash uninstall.sh` in the source folder. This keeps settings, vocabulary, models and history on the Mac.
- **Erase the app and its local data** with `bash uninstall.sh --purge`. This permanently removes saved dictations, settings, vocabulary, downloaded models and statistics.

## Optional spelling model

For local Qwen3 spelling comparisons, use a compatible native Python environment with venv and pip. From the source folder, run the following before installation. If Dictator is already installed, this rebuilds it with the optional worker.

```sh
bash Scripts/prepare-spelling.sh --fetch
bash Scripts/prepare-spelling.sh --check
bash install.sh
```

This downloads pinned MLX packages and Qwen3 0.6B 4-bit files. The app never downloads them during dictation. See the [model notices](LocalSpelling/NOTICE.txt).

## Build and verification

The installer uses [FluidAudio](https://github.com/FluidInference/FluidAudio), [Parakeet](https://huggingface.co/FluidInference/parakeet-tdt-0.6b-v3-coreml) and the [Silero voice detector](https://huggingface.co/FluidInference/silero-vad-coreml). See [attributions](Resources/Attribution.txt).

- `bash install.sh --build-only` builds and locally signs a staged app without replacing an installation or installing speech models. It prints the app path on the last line.
- `swift test --jobs 4 --filter WebEditorTests` checks simulated browser focus without sending input to your desktop.
- `bash install.sh --check` checks the installed signature and reports status from the running app. **Microphone → Run timing test** is a separate, interactive test.
