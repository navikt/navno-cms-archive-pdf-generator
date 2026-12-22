# AGENTS.md

This file has the rules for changing navno-cms-archive-pdf-generator, and the reason for each rule.
[README.md](README.md) shows how the app is deployed and called.

The app converts an HTML document to a PDF, for the viewer of the CMS archive. It is Gotenberg, which converts HTML to
PDF with Chromium, run as an app on Nais. The repository has no code of its own. It was set up on 2026-12-02 from
`PLAN-pdf-service.md` in `navno-cms-archive-supplemental`. The template was team fager's Gotenberg app,
`ekspertbistand-gotenberg9` in navikt/ekspertbistand.

**The app has not been deployed.** On 2026-12-02 the workflows built and pushed the image four times, and the smoke test
failed each time: the allow list blocked the font, so the PDF had the fallback font. The two other checks passed. The
allow list was corrected the same day, and an image with the correction has not been built yet.

## Files

| File                                          | What it is                                                                                                       |
| --------------------------------------------- | ---------------------------------------------------------------------------------------------------------------- |
| `Dockerfile`                                  | The Gotenberg image: pinned, with Debian's newest packages, and with Gotenberg's settings                        |
| `.nais/config.yml`                            | The app on Nais. A Handlebars template, with the variables in `vars-dev.yml` and `vars-prod.yml`                 |
| `.nais/vars-dev.yml`, `.nais/vars-prod.yml`   | The apps that may call the app in each environment, and the ingress in dev                                       |
| `.github/workflows/build.yml`                 | Builds and pushes the image, and runs the smoke test on it. `build-deploy-prod.yml` and `deploy.dev.yml` call it |
| `.github/workflows/build-deploy-prod.yml`     | Builds main and deploys it to prod. `deploy.prod.yml` and `base-image-refresh.yml` call it                       |
| `.github/workflows/deploy.prod.yml`           | Deploys main to prod at each push to main, and makes a release on GitHub                                         |
| `.github/workflows/base-image-refresh.yml`    | "Refresh base image": deploys main to prod again every Sunday at 23:17                                           |
| `.github/workflows/deploy.dev.yml`            | Started by hand. Deploys the branch it is run on to dev                                                          |
| `.github/workflows/pr-checks.yml`             | Builds the image, and runs the smoke test on it, for each pull request                                           |
| `.github/dependabot.yml`                      | The team's shared setup: groups GitHub Actions updates on Mondays; npm settings have no manifests here           |
| `scripts/smoke-test.sh`                       | Runs the image the way Nais runs it, converts `test/document.html`, and checks the PDF                           |
| `test/document.html`                          | The page that the smoke test converts                                                                            |

## Rules

- **Gotenberg's settings are environment variables in the Dockerfile, not in `.nais/config.yml`.** The smoke test runs
  the image, so it runs with the settings that the app has on Nais. It couldn't use settings in the Nais file. Team
  fager has them in their Nais file.
- **The image is Gotenberg's `-chromium` variant, pinned with its tag and its digest.**
  - The variant leaves out LibreOffice, which the archive doesn't use.
  - With the digest, every build uses the same base image until the pin changes.
  - The initial version, 9.10.3, was the newest that had been out for at least three days, matching the
    `minimumReleaseAge` used by pnpm in the other archive repositories.
  - The shared Dependabot configuration has no Docker entry. Update the tag and digest together in the Dockerfile
    and let the pull request smoke test check the new image.
- **The image is built without the cache, and it upgrades Debian's packages.** Gotenberg's releases come out later than
  Debian's security updates, and Chromium is one of Debian's packages.
  - With the cache, the layer with `apt-get upgrade` would be reused, and the image would keep the packages of its
    first build.
  - "Refresh base image" builds it again every week. Gotenberg's image is pinned, so what a new build gets is Debian's
    newest packages, and not a newer base image.
  - curl is removed, as fager does. It is in the image for Docker's health checks only, and Nais uses HTTP probes.
- **Chromium loads only the files in the request and the font on `cdn.nav.no`.** `CHROMIUM_ALLOW_LIST` in the
  Dockerfile allows them, and `accessPolicy.outbound` lets the pod reach `cdn.nav.no` and no other host. A document is
  archived HTML, and nothing in it should make the app fetch anything from anywhere. If `archive.css` in
  navno-cms-archive-ingestion loads its font from another URL, change both: the allow list, so that Chromium may load
  it, and `outbound`, so that the pod can reach the host.
  - **The font takes two entries in the allow list, because Gotenberg 9 checks a URL in two places.** Chromium's
    traffic goes through a proxy in Gotenberg, which sees only the host of an HTTPS request, and checks it as
    `https://cdn.nav.no/`. Gotenberg also checks each request in Chromium, with its full URL. `^https://cdn\.nav\.no/$`
    passes the proxy, and `^https://cdn\.nav\.no/aksel/fonts/` passes the check in Chromium, which blocks any other
    file on `cdn.nav.no`. The first allow list had only the URL of the font, so the proxy blocked the font. The smoke
    test found it on 2026-12-02.
  - **Each entry starts with `^` and a literal URL, and ends the host with `/`.** The entries are separated by commas.
    Gotenberg warns when it starts about an entry that may match more than intended. It warned about the first list,
    `^(file:///tmp/|https://cdn\.nav\.no/aksel/fonts/).*`, because its two branches don't start the same way.
  - **`^file:///tmp/` is for the files that a request sends with the page.** Gotenberg doesn't check the page itself
    against the list, and it only lets a page load files from the directory of its own request.
- **JavaScript is off.** The documents from the new archive have no scripts. A script that is still in an archived page,
  such as a page in one of today's viewers, must not run while the page is converted.
- **Gotenberg calls no URL that a request gives.** `API_DISABLE_DOWNLOAD_FROM` turns off `downloadFrom`, which fetches
  files from URLs in the request. `WEBHOOK_DISABLE` turns off the webhook, which sends the PDF to a URL in the request.
- **Two conversions run at a time.** `CHROMIUM_MAX_CONCURRENCY` is 2, where Gotenberg's default is 6, in a pod with
  2 GiB of memory. The rest wait in Gotenberg's queue. The memory is the same as fager's. Neither the memory nor the
  number of conversions has been measured for the pages of the archive.
- **Two of fager's settings are left at Gotenberg's defaults.** Those are `CHROMIUM_DENY_LIST` (`file:` URLs outside
  `/tmp`) and `CHROMIUM_RESTART_AFTER` (a restart of Chromium after 100 conversions). fager sets both to the same
  values as the defaults.
- **In prod, only the apps in `callers` can call the app, and only from inside the cluster.** Gotenberg has no login,
  so the app has no ingress in prod. In prod there is no caller yet. In dev the XP viewer (`navno-xp-archive`) is a
  caller.
- **In dev, the app also has an ingress on `intern.dev.nav.no`, so that it can be tried from a laptop.** That domain
  answers only machines on naisdevice. The rules in `accessPolicy.inbound` don't apply to traffic through an ingress,
  so anyone on naisdevice can convert a document with the app in dev. That was added on 2026-12-03, to try the app
  with pages from the archive before a viewer calls it. Before that, nothing outside the cluster could reach the app,
  and only the XP viewer could call it. The ingresses are in `vars-<environment>.yml`, and `vars-prod.yml` has none.
  README.md shows the commands, under "Try it in dev".
- **A pod gets 40 seconds to stop.** Nais uses 5 seconds before it sends SIGTERM. Gotenberg then waits up to 30 seconds
  for the conversions it has started (`GOTENBERG_GRACEFUL_SHUTDOWN_DURATION`), and a conversion can take up to 30
  seconds (`API_TIMEOUT`). With Nais's default of 30 seconds, Gotenberg would have 25 of its 30 seconds.
- **The smoke test runs the image the way Nais runs it.** The root filesystem is read-only and only `/tmp` can be
  written to. The process has no capabilities, and it can't gain privileges. `HOME=/tmp` in the Dockerfile is there
  because of the read-only root filesystem. The test checks three things in the PDF:
  - The text of a closed `<details>` is in it. That needs print media and Chromium 131 or later, for the rule in
    `archive.css` that prints a closed `<details>`.
  - The text that a script in the page adds is not in it.
  - It has no monospace font. The page falls back to monospace, so a monospace font in the PDF means that Source
    Sans 3 was not loaded from `cdn.nav.no`.

  `test/document.html` has the first `@font-face` rule and the print rule from `archive.css`. When either changes
  there, change it in the test page too.

- **The workflows have the names and the structure of team navno's other repositories.** navno-ci's README describes
  them, under "Weekly base image refresh". `base-image-refresh.yml` is a copy of the file in those repositories, byte
  for byte, so that the team's tools, which run "Refresh base image" in each of the team's repositories, find it here.
  Change it only as it changes in the other repositories. The one difference is the build: navno-ci's shared builds
  are for Node and the JVM, so `build.yml` builds the image with `nais/docker-build-push` itself. The image suffixes
  are the ones in navno-ci's README, `release-main` for prod and `dev-deploy` for dev. Half of the team's repositories
  use `prod` and `dev` instead.
- **Prod is deployed at each push to main, as in the team's other repositories.** The refresh deploys main to prod
  every Sunday whatever is on it. If prod were deployed by hand, a change on main would still reach prod on the next
  Sunday, without anyone deploying it.
- **The app runs in prod, although no app calls it there yet.** Each push to main and each refresh deploys it. It costs
  the resources of one pod, as `.nais/config.yml` asks for them.
- **The refresh deploys prod only, as in the team's other repositories.** Dev has the packages of the last "Deploy to
  dev".
- **In a deploy, the smoke test runs on the image that was pushed.** `nais/docker-build-push` builds and pushes the
  image, and the test then runs on it. So it tests the image that is deployed. The runner pulls it with the action's
  login to the registry. An image that fails the test stays in the registry, but it is not deployed.
- **On GitHub, a failed smoke test writes why as annotations.** One has the reason, and one has Gotenberg's warnings,
  which name each URL that it blocked. The page of a run shows its annotations to everyone. The log of a step is shown
  only to those who are signed in, and `gh` can read it only with a token that is authorized for navikt's SSO.
- **What a request must have is in README.md.** Gotenberg's defaults differ: Letter paper, no backgrounds, and no wait
  until the network is idle, which can print the page before the font has loaded.

## Not known

- **How long a conversion takes, and how much memory and CPU it uses.** The resources in `.nais/config.yml` are guesses
  until that has been measured. It is step 2 of the plan.
- **Whether the smoke test passes with the corrected allow list.** Before the correction, its two other checks passed,
  with Gotenberg 9.10.3 and Chromium 156 from Debian 13. If the PDF still has the fallback font, Gotenberg's warnings
  name the URL that it blocked.

## Comments

A comment says why, next to the line it explains. Use plain words, as in the other repositories of the archive.
