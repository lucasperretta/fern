# 📱 Versions inside a running app

A version is easiest to judge among the real header, data and neighbors. On an empty page every version looks fine.

## 🛠️ Build them

- Work in a development copy. Nothing of this is merged, released or installed for daily use.
- **Put them on the screen they are for,** also when the thing is new but would live there, such as another card in the settings. Keep how the screen gets its data; swap only what is drawn.
- Choose the version by the address, such as `?variant=by-day`. Without it, the screen is today's. An app without addresses gets a switch that exists only in development.
- Only if no existing screen fits, add a temporary one the way the project adds screens, with `prototype` in its name.
- Give each version its own component, named after it. They may share a small part such as a header, never the whole layout: each must be free to arrange the screen differently.
- Use the project's own components and styles.
- Versions only read. A button that would save, send or delete does so to a stand-in.
- Leave out tests and finer error handling; it only has to run.

## 🔀 The switcher

One strip floats at the bottom center: an arrow back, the version's name, an arrow forward, today's included, and round again at the end.

- An arrow changes the address, so a version survives a reload and can be linked.
- The keyboard's left and right arrows do the same, except while someone types in a field.
- It looks clearly different from the app, and production builds leave it out.

## 🤝 Hand over

Start the app, check every version, and give one link per version. If it doesn't run where they are, send screenshots.

After the pick, rewrite the chosen version into the screen properly, and remove the others, the switcher and any temporary screen.
