# Citation Panel for Word

A citation side panel for Microsoft Word 365 (Windows and Mac), built as an Office Add-in.

## Folder layout
| Folder | What it is |
|---|---|
| `docs/` | The panel itself (HTML/JS). GitHub Pages publishes this folder; `npm start` serves the same folder locally. |
| `manifests/` | `manifest-local.xml` (testing, localhost) and `manifest-github.xml` (published). |
| `scripts/` | Local https server. |

## Test locally
```
npm install          (first time only)
npm start            (keep running; accept the certificate prompt the first time)
npm run sideload     (in a second window: opens Word with the LOCAL panel)
```
Edit files in `docs/`, then right-click inside the panel > Reload.

## Publish
`git add . ; git commit -m "message" ; git push` - GitHub Pages updates in about a minute.
Users load `manifests/manifest-github.xml` once.
