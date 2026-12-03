# navno-cms-archive-pdf-generator

Converts an HTML document to a PDF, for the viewer of the CMS archive.

- It is Gotenberg, which converts HTML to PDF with Chromium, as an app on Nais. This repository has no code of its own:
  it has a Dockerfile, the Nais files, the workflows and a smoke test.
- The viewer sends a complete HTML document, and gets one PDF back. The viewer builds the document, and it builds the zip
  when the user wants many versions.
- Chromium loads nothing but the files in the request and the font on `cdn.nav.no`, and it runs no scripts.

[AGENTS.md](AGENTS.md) has the reason for each setting. The plan that the app comes from is
`PLAN-pdf-service.md` in `navno-cms-archive-supplemental`.

## Call it

Only the apps in `callers` in `.nais/vars-dev.yml` and `.nais/vars-prod.yml` can call the app from inside the cluster.
Each of them also has to list `navno-cms-archive-pdf-generator` under `accessPolicy.outbound.rules` in its own Nais
file. Inside the namespace the URL is `http://navno-cms-archive-pdf-generator`. In dev the app also has the URL
`https://navno-cms-archive-pdf-generator.intern.dev.nav.no`, which answers machines on naisdevice: see
[Try it in dev](#try-it-in-dev). The app has no ingress in prod.

A request sends the document as the file `index.html`:

```bash
curl --form 'files=@page.html;filename=index.html' --form-string emulatedMediaType=print --form-string paperWidth=8.27in --form-string paperHeight=11.69in --form-string printBackground=true --form-string skipNetworkIdleEvent=false --output page.pdf http://navno-cms-archive-pdf-generator/forms/chromium/convert/html
```

| Field                       | Value               | Why                                                                                                                                                                                                            |
| --------------------------- | ------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `emulatedMediaType`         | `print`             | `archive.css` prints a closed `<details>` with its content, but only with print media. Build the document with `renderDocument(page, { css, details: 'open' })` as well, and the PDF has everything either way |
| `paperWidth`, `paperHeight` | `8.27in`, `11.69in` | A4. Gotenberg's default is Letter                                                                                                                                                                              |
| `printBackground`           | `true`              | Gotenberg leaves out the backgrounds by default, such as the grey behind the head of a table                                                                                                                   |
| `skipNetworkIdleEvent`      | `false`             | By default Gotenberg doesn't wait until the network is idle, and can print the page before the font has loaded                                                                                                 |

The answer is the PDF. A conversion that takes more than 30 seconds fails (`API_TIMEOUT`).

Two more things a request can have, and neither has been tried here:

- **A header or a footer**, such as the title, the time of the snapshot and the page numbers. Send `header.html` or
  `footer.html` as files too. Gotenberg puts the page number and the number of pages in the elements with the classes
  `pageNumber` and `totalPages`. It loads no stylesheets in these two files, so their styles have to be inline.
- **PDF/A-2b**, with `--form-string 'stages=[{"op":"remediate","profile":"PDF/A-2b"}]'`. That is how team fager gets
  PDF/A-2b from their Gotenberg app.

## Try it in dev

From a machine on naisdevice, convert an archived page with the app in dev. None of these commands has been run against
the app yet.

**1. Make the document**, in navno-cms-archive-ingestion. The quickest way parses a page from the site, and makes the
same document as the viewer makes from a snapshot of that page:

```bash
node src/cli.ts parse https://www.nav.no/aap --document > page.html
```

To convert a snapshot that the archive in dev has, read it and the stylesheet from OpenSearch. naisdevice has to have
access to Aiven in dev. `nais app env navno-cms-archive-ingestion --environment dev-gcp --team navno` shows the name of
the secret with the variables `OPEN_SEARCH_*`, in the column `Source`:

```bash
secret=<the name after Secret/>
```

```bash
json="$(nais secret get "$secret" --environment dev-gcp --team navno --with-values --output json --reason 'Converting a snapshot with the PDF app')"
export OPEN_SEARCH_URI="$(jq -r '.data[] | select(.key == "OPEN_SEARCH_URI").value' <<< "$json")"
export OPEN_SEARCH_USERNAME="$(jq -r '.data[] | select(.key == "OPEN_SEARCH_USERNAME").value' <<< "$json")"
export OPEN_SEARCH_PASSWORD="$(jq -r '.data[] | select(.key == "OPEN_SEARCH_PASSWORD").value' <<< "$json")"
```

The URLs of ten pages that the archive has:

```bash
curl --silent --fail --user "$OPEN_SEARCH_USERNAME:$OPEN_SEARCH_PASSWORD" "$OPEN_SEARCH_URI/ingestion-pages-v1/_search?q=status:page&size=10" | jq -r '.hits.hits[]._source.lastSeenUrl'
```

The latest snapshot of one of them, and the stylesheet. The pages in dev have the origin `https://www.ekstern.dev.nav.no`:

```bash
curl --silent --fail --user "$OPEN_SEARCH_USERNAME:$OPEN_SEARCH_PASSWORD" --header 'Content-Type: application/json' --data '{"size":1,"query":{"bool":{"filter":[{"term":{"url":"https://www.ekstern.dev.nav.no/aap"}},{"term":{"status":"page"}}]}},"sort":[{"number":"desc"}],"_source":["html","title","lang"]}' "$OPEN_SEARCH_URI/ingestion-snapshots-v1/_search" | jq '.hits.hits[0]._source' > snapshot.json
```

```bash
curl --silent --fail --user "$OPEN_SEARCH_USERNAME:$OPEN_SEARCH_PASSWORD" "$OPEN_SEARCH_URI/ingestion-state-v1/_doc/stylesheet" | jq -r '._source.css' > archive.css
```

Then make the document with `renderDocument()`, as the viewer will:

```bash
node --input-type=module --eval "
import { readFileSync } from 'node:fs';
import { renderDocument } from './src/parser.ts';
const page = JSON.parse(readFileSync('snapshot.json', 'utf8'));
process.stdout.write(renderDocument(page, { css: readFileSync('archive.css', 'utf8'), details: 'open' }));
" > page.html
```

**2. Convert it.** The command writes the status and the time the conversion took:

```bash
curl --form 'files=@page.html;filename=index.html' --form-string emulatedMediaType=print --form-string paperWidth=8.27in --form-string paperHeight=11.69in --form-string printBackground=true --form-string skipNetworkIdleEvent=false --output page.pdf --write-out '%{http_code} in %{time_total} seconds\n' https://navno-cms-archive-pdf-generator.intern.dev.nav.no/forms/chromium/convert/html
```

**3. Look at the PDF.** It should have the content of every accordion, and the font Source Sans 3. `pdffonts page.pdf`
lists the fonts. If the answer is not 200, `page.pdf` has Gotenberg's message instead of a PDF.

## Deploy

The workflows are the same as in team navno's other repositories:

- **Prod:** each push to main deploys main to prod, with the workflow "Deploy to prod". It also makes a release on
  GitHub.
- **Every Sunday at 23:17** the workflow "Refresh base image" builds main again and deploys it to prod, so that the
  image has Debian's newest packages, Chromium included. "Run workflow" on it does the same at once.
- **Dev:** run the workflow "Deploy to dev" on the branch you want there. The refresh doesn't deploy to dev, so dev
  has the packages from the last time this was run.

Each deploy builds the image, runs the smoke test on it, and deploys it if the test passes. The workflow "PR checks"
builds the image and runs the smoke test on each pull request, also on those from Dependabot, which updates Gotenberg.
When the test fails, the page of the run shows why in its annotations, also to those who are not signed in to GitHub.

Before the first deploy:

1. The repository has to be on GitHub, as `navikt/navno-cms-archive-pdf-generator`.
2. In Nais Console, add the repository to team navno, before the first push to main. That push deploys to prod, and
   until the repository is added, the workflows can neither push the image nor deploy it. If main was pushed first,
   run "Refresh base image" when the repository has been added.
3. For an app to call this one, add it to `callers`, and add this app to the outbound rules of that app.

## Run it locally

It needs Docker, and poppler for the smoke test (`brew install poppler`).

```bash
docker build --tag navno-cms-archive-pdf-generator .
```

```bash
scripts/smoke-test.sh navno-cms-archive-pdf-generator
```

The smoke test runs the container the way Nais runs it, converts `test/document.html`, and checks three things in the
PDF:

- The text of a closed `<details>` is in it. That shows that the request asked for print media, and that the image has
  Chromium 131 or later.
- The text that a script in the page adds is not in it. That shows that JavaScript is off.
- It has no monospace font. The page falls back to monospace, so a monospace font means that Source Sans 3 was not
  loaded from `cdn.nav.no`.

To convert other documents, start the container, and send them to port 3000 with the `curl` command above:

```bash
docker run --rm --read-only --tmpfs /tmp:rw,exec,mode=1777 --publish 3000:3000 navno-cms-archive-pdf-generator
```

## Update Gotenberg

Dependabot proposes a new version of the image on Mondays, 7 days after a minor or a patch release, and 14 days after
a major one. "PR checks" runs the smoke test on it. To try it in dev first, run "Deploy to dev" on the branch of the
pull request. The merge deploys it to prod.
