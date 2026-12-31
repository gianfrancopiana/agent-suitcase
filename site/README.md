# agentsuitcase.com

One page, with no build step. `motion.js` plays the small animations. Without it, or with reduced motion, the page shows everything at once.

- To preview it, run `python3 -m http.server 8790 --directory site` in the root of the repo.
- `/download` downloads `Agent-Suitcase.dmg` from the newest GitHub release. The redirect is in `vercel.json`. It works only when the repo is public and has a release. See `RELEASING.md`.
- The files `img/claude.webp` and `img/chatgpt.webp` show the logos of Anthropic and OpenAI. Do not change their colors, and do not put anything on them. Neither company has given permission to use them.
- The font is Geist. Its license is `font/LICENSE.txt`.
- The site is the Vercel project `v0-agentsuitcase-com`. To make a preview, run `vercel deploy` in this folder.
