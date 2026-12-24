# Landing page

Plain HTML, CSS and JavaScript with no build step. Preview it with:

```sh
python3 -m http.server 8000 --directory site
```

Then open http://localhost:8000.

- `app.js` holds the film controls and the trackpad demo. Its presets mirror `Layout.preset` in `Pad.swift`, so change both together.
- `films/film.js` draws every video frame from a time value. After an edit, run `node films/render.mjs` (or name one film) to rebuild `media/`. It needs Playwright with Chromium, ffmpeg and the Inter font.
