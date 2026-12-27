# 🪟 Pages they pick in

The page sends the pick to a small receiver on the person's computer. The receiver then ends, and that wakes you.

## 🛠️ Make it

1. Copy [page.html](../assets/page.html) and [receive.py](../scripts/receive.py) into a temporary folder. In the page, replace the two samples, a choice and an amount, with your versions in their real place; leave the script as it is.
2. Run `python3 receive.py page.html ready.html` as a background command. It writes `ready.html` and prints its address, `READY http://127.0.0.1:…/`.
3. Look at the page yourself, without pressing Submit.
4. Show `ready.html` inside the chat if a tool can do that (T3 Code: `html_render`). Otherwise open the printed address in their browser.
5. Under the page, write the printed address as a link, `[Open the page](…)`. On a phone the page in the chat can't send; the link can, if their app opens it through the computer.

## 📋 What holds for every page

- **The pick:** a full-width **Submit** button at the end sends everything at once. Under it, one button copies the pick as text. No other copy button and no notes box.
- **Nothing chosen for them:** no question starts with an answer, and one left open arrives as "still open". A slider starts at today's amount and counts once touched.
- **If it can't send,** it says so as soon as it opens and puts copying first.
- **Inside the chat** it uses the chat's language and theme colors, and the project's accent color if it has one (`--main` in the sample). It has no background, title or decoration of its own. A file they open by itself keeps its own look.
- **It stays on their computer.** Putting it online, or opening the receiver to a network, is their decision.

## 📬 While you wait

- If a background command's end doesn't wake you, wait for the receiver in a normal command once nothing else is left.
- If you go on working, keep commands short: a pick is read when one ends.
- `PICK` is followed by their answers, one line per question. It settles those questions and nothing else.
- `NO PICK` means the time ran out. That is no answer: say the page is closed, and start it again when they want to pick.
- The pick may also come as pasted or typed text.
- After a page with one question, Submit is the pick and no card follows. After one with several, confirm them once, all on one card.
- **One receiver at a time.** Stop it, and any waiting mark you set in the chat, before you show a newer page and once the pick came another way or isn't needed. The older page then says it is closed.
