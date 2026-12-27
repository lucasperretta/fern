# 🧪 A demo to try out logic

For rules that may feel wrong in use, such as "can a booking be moved after it was paid?" The demo is one HTML file, opened with a double click.

If the question is whether one set of rules holds, one model is enough. If it is which behavior is better, let the page switch between the versions, today's included, with the same scenarios.

## 🧠 The logic

- Write the question down first; everything in the demo serves it.
- Keep the rules in one script block of their own, as plain functions: state and action in, new state out. They never touch the page, so they can go into the product later.
- Keep the state in memory. If the question is about storage itself, use a scratch file or database whose name says it can be wiped.
- No framework, server, tests, or cases for later.

## 🖱️ The page, from top to bottom

1. **The question,** in one line, and beside it that this is a throwaway demo, not the product.
2. **The current state,** as labeled fields, not raw data. It is redrawn after every press and shows what changed.
3. **A button for every action,** always there, in any order. If the rules forbid it, say why.
4. **Scenarios,** one per tab: the normal case, an awkward one, and one that should be refused. Each says what to watch for and has its steps as real buttons. Starting one resets the state.

Use its users' words, not the code's. Keep it plain, without animation.

## 🤝 Hand over

Click through every scenario yourself, then give them the file and say that it is thrown away afterward. "That shouldn't be possible" is what the demo is for: change the rule or add their case, and let them try again.

"You decide" settles the open rule in the demo; building it takes a yes of its own. Then take the rules into the product with its tests, and remove the page.
