# The AI assistant

**Settings → Advanced → AI Assistant.** You write in your own words what you want from your Mac, and a language model that runs on this Mac
answers. It can explain readings and propose changes. It cannot change anything: that takes your click on a card.

**State: new in 2.9.0.** Nobody has yet applied a change through it on a real Mac. Everything that changes a Mac was tested with invented
readings, a pretend helper and a pretend `batt`. The model and the connection were tried for real, see [What was checked](#what-was-checked).

## What you need

- PerfLimiter with this page, macOS 14 or newer, Apple silicon.
- [DENBOX AI](https://openiteration.github.io/DENBOX-AI-Website/) 0.19.1 or newer, opened once after installing. With an older one PerfLimiter says
  that your DENBOX AI is too old. PerfLimiter never installs or updates DENBOX AI by itself.
- A model that fits your Mac. The smallest that worked well here takes about 3 GB on the disk and 3.6 GB of memory.

Nothing else: no account, no key, no payment. After a model is there, it works without internet.

## Using it

1. Switch on **AI Assistant**. Off, there is no model in memory, no program, no check in the background and no network.
2. Press **Connect**. The assistant gets a key of its own from DENBOX AI, which you can take back on the page **Permissions**.
3. Choose a model on the page **Models**. Models that DENBOX AI has already appear there and are not loaded twice. Your choice does not change the
   one DENBOX AI uses. You can also download a recommended model, search Hugging Face, or name a folder or a GGUF file you have already.
4. Write what you want: “My fans are loud, what can I do?”, “Limit the GPU to 60 %”, “Stop charging at 80 %”, “I’ll render video for two hours”.
5. A proposal comes as a card with the value now, the value after, what it costs you and how to go back. **Apply Changes** does it, **Edit** lets you
   choose another value, **Cancel** drops it. Afterwards the card says what was read back, and offers **Undo**.

With the assistant on, the panel has a row for it, and ⌘K finds it. All of them show the same conversation.

**You are always first.** If you move a setting by hand after the assistant changed it, Undo leaves your value alone and says so. **Restore everything**
works as before and withdraws open cards.

## What it can propose

CPU and GPU level · limits off · GPU memory · fan speed · charge limit, stop and resume charging, charge full once, charge reminder · CPU budget and
memory alert for an app · profiles · Optimize · Sustained performance · brightness ceiling · Keep awake · goals.

Only what your Mac can do right now is offered to the model. The rest it explains, with the reason that Expert Mode gives as well. No Mac app can set a clock
frequency, a voltage, a GPU limit for one app or the Neural Engine, so there is no such proposal, whatever the model writes.

A number you write is the number on the card. If it cannot be set, there is no card with another number, but a sentence that says why. Fans go in steps of 50 rpm, and the card says so.

## Privacy

- The model runs on this Mac. Questions, answers and readings do not leave it.
- The model is given the readings that belong to your question, and the names of running apps if you allow that. Under each answer you can see what it was given.
  Never window titles, files, serial numbers, passwords or your conversations in DENBOX AI.
- The conversation is kept in memory and is gone when PerfLimiter quits.
- Hugging Face is contacted only when you press a button that names it. It gets the model names or the words of your search, nothing about your Mac.
- The key lies in `~/Library/Application Support/PerfLimiter/assistant-link`, readable only by you.

## How it is built

```
you ── card ── AssistantHands ── the same functions the sliders use ── helper or batt
        ▲
        │ typed proposal (AssistantAction)
AssistantReader ◄── text ── AssistantLink ══ pipe ══ assistantlink.py (DENBOX AI) ── assistantworker.py ── MLX or llama.cpp
```

| File | What it does |
|---|---|
| `AssistantAction.swift` | The complete list of proposals with their fields and ranges, and the reader that accepts nothing else |
| `AssistantPrompt.swift` | What the model is told: its rules, what is on offer now, the readings |
| `AssistantLedger.swift` | The cards: one open at a time, approved once, out of date after five minutes or when the value has moved |
| `AssistantWire.swift` | The messages between the two apps |
| `AssistantHands.swift` | Checks a proposal, does it after the click, reads it back, and undoes it |
| `AssistantReadings.swift` | Which readings and which controls belong to a question |
| `AssistantLink.swift` | Finds DENBOX AI, checks its signature name, starts and ends its program |
| `AssistantDesk.swift` | The one state behind the page, the panel and ⌘K |
| `AssistantViews.swift`, `AssistantPages.swift` | What you see |

**The model has no hands.** Its answer is text. `AssistantReader` looks for one JSON object with a known name, exactly the known fields and values in range. Anything else is
dropped. The result is a Swift value, never a command, a script or a message for the helper. DENBOX AI never sees PerfLimiter’s helper.

**The connection** is a pipe to a program that PerfLimiter starts and that ends with it. There is no port and no service. The program checks that a PerfLimiter started it and that the key fits. The messages are described in
`docs/ASSISTANT_LINK.md` of DENBOX AI. The check goes by the signature’s name. Both apps are signed without an Apple certificate, so another program run by the same user could take that name. It would
reach the models of that user, and none of PerfLimiter’s controls.

**DENBOX AI goes first.** When it starts a task of its own, the assistant’s model leaves memory at once, and a question waits until DENBOX AI is done.

## What it costs

Measured on 29 December 2026 on a MacBook Pro with M4 Max and 48 GB, macOS 27.3, with Qwen3-VL-4B-Instruct-4bit, six seconds per state, one run. The first columns belong to the test program that holds
PerfLimiter’s assistant without a window, so what drawing the page costs is not in them. The GPU and the watts are those of the whole Mac.

| State | PerfLimiter side: CPU | DENBOX AI’s programs: CPU of one core | Their memory | GPU in use | Whole chip |
|---|---:|---:|---:|---:|---:|
| 1 Assistant off | 0.0 % | no program | 0 | 0 % | 8.6 W |
| 2 On, page never opened | 0.0 % | no program | 0 | 0 % | 9.2 W |
| 3 Chat open, no model in memory | 0.0 % | 0.0 % | 32 MB | 0 % | 8.4 W |
| 4 Model in memory, nothing asked | 0.0 % | 0.0 % | 3.6 GB | 0 % | 8.9 W |
| 5 Writing an answer | 1.1 % | 43 % | 4.1 GB | 62 % | 120 W |
| 6 Chat closed, program ended | 0.0 % | no program | 0 | 0 % | 7.2 W |
| 7 Model unloaded, chat open | 0.0 % | 0.0 % | 42 MB | 0 % | 7.1 W |
| 8 Memory is short | not measured, see below | | | | |
| 9 DENBOX AI at work, a question waits | 0.1 % | 0.0 % | 3.6 GB | 0 % | 7.7 W |

- The differences between the idle states (7 to 9 W) are what other apps did meanwhile. The assistant adds nothing that could be seen.
- **While it writes, it is a heavy load:** the chip took 120 W, 36 W of it on the GPU. An answer takes a few seconds.
- The first words came after 0.5 to 1.7 seconds, then about 150 tokens a second.
- State 8 was not brought about on a Mac that is in use. That the model leaves at macOS’s warning is tested with a pretend warning.
- In state 9 the test took DENBOX AI’s engine lock; no second model ran. The assistant let go of its engine within a twentieth of a second. The 3.6 GB in that row show that the worker’s memory was still counted
  during those three seconds.
- PerfLimiter grows by about 1.2 MB. No model and no engine is in it.

## What was checked

**With a real model, the real connection and an invented Mac** (`AssistantTrial.swift`), Qwen3-VL-4B-Instruct-4bit:

- 30 requests that were used while the instructions were written: 28 of 30 right in the last run. Earlier runs gave 24 to 27.
- 20 other requests, asked once: 17 of 20. That is the fairer figure. Wrong were: “My fans are too loud” (it proposed faster fans), one memory size it called already set, and one game goal that would have changed nothing.
- No command reached the pretend helper without a click in any run.
- Since then PerfLimiter itself drops fan speeds that go the wrong way: no faster fans for “too loud”, no slower ones for “too hot”. And when a request names an app, a card with a GPU level says that it is for the whole Mac. The figures above are from before. Asked once more afterwards, it was 28 of 30 and 19 of 20; the second set is no longer new, because the fan rule was made after one of its misses.

A small model also explains some things wrongly, for example which direction makes fans quieter. The values and texts on the card come from PerfLimiter and not from the model, so read the card. A larger model may do better; none was tried.

**GGUF:** a tiny model made for the test, which can only write “Hey”, was named as a file, loaded by the real llama.cpp of DENBOX AI, streamed over the real connection and unloaded. Its model test failed, as it should. A real GGUF model was not tried.

**Only simulated:** every change to limits, fans, memory, charging, apps, profiles and goals through the assistant, all seven demonstrations, undo, and the reading back.

**Not tried at all:** the assistant with the real helper and the real `batt`; a download or a search at Hugging Face through this page; a useful answer from a GGUF model (see below);
any other Mac than the one above; use by a person with VoiceOver.

### Run the trial yourself

It needs a folder with a DENBOX AI that has the link and a data folder with a model, and changes nothing on the Mac:

```bash
PERFLIMITER_ASSISTANT_RIG=/path/to/folder swift test --filter WholeAppAssistantTrial
```

`PERFLIMITER_ASSISTANT_UNSEEN=1` asks the twenty other requests, `PERFLIMITER_ASSISTANT_COSTS=1` measures the table above. The program that runs the tests has to carry the signature name `com.perflimiter.app`, because DENBOX AI refuses others.

## If something goes wrong

| It says | What to do |
|---|---|
| DENBOX AI is not there | Install it from its website, then open the page again |
| DENBOX AI is too old | Update it. Your models stay |
| It waits for DENBOX AI | DENBOX AI is answering or making something. Your question comes next; **Stop** drops it |
| There is not enough memory | Close an app or choose a smaller model |
| It explains, but proposes nothing | The model failed the test for proposals. **Test** it again or choose another |
| No card for what you asked | The answer names the reason: no control on this Mac, a limit in the way, or too hot |
