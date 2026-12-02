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

Only the apps in `callers` in `.nais/vars-dev.yml` and `.nais/vars-prod.yml` can call the app. Each of them also has to
list `navno-cms-archive-pdf-generator` under `accessPolicy.outbound.rules` in its own Nais file. Inside the namespace the
URL is `http://navno-cms-archive-pdf-generator`. The app has no ingress.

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
