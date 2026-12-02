#!/usr/bin/env bash
# Runs the image the way Nais runs it, converts test/document.html to a PDF, and checks the PDF.
#
#   scripts/smoke-test.sh <image>
#
# It needs Docker, curl, and pdftotext and pdffonts from poppler-utils (`brew install poppler` on macOS). The container
# has to reach cdn.nav.no, for the font. When a check fails, the script writes the log of Gotenberg and exits with 1.
set -euo pipefail

image="${1:?Usage: scripts/smoke-test.sh <image>}"
port="${SMOKE_TEST_PORT:-3000}"
origin="http://127.0.0.1:$port"
root="$(cd "$(dirname "$0")/.." && pwd)"
work="$(mktemp -d)"
container="pdf-generator-smoke-test-$$"

# On GitHub, writes an annotation: annotate <error|warning> <title> <message>. The page of a run shows its annotations
# to everyone, and the log of a step only to those who are signed in.
annotate() {
	[ "${GITHUB_ACTIONS:-}" = true ] && [ -n "$3" ] || return 0
	local message="$3"
	# Unquoted, because bash 3.2 on macOS keeps quotes in a replacement, and bash 5 removes them
	message="${message//\%/%25}"
	message="${message//$'\r'/%0D}"
	message="${message//$'\n'/%0A}"
	echo "::$1 title=$2::$message"
}

finish() {
	local status=$?
	if [ "$status" -ne 0 ]; then
		echo "--- The log of Gotenberg" >&2
		docker logs "$container" >&2 || true
		# Gotenberg logs a URL that it blocks as a warning, so they are the first place to look
		annotate warning "Gotenberg's warnings" "$(docker logs "$container" 2>&1 | grep -E '"level":"(warn|error)"' || true)"
	fi
	docker rm --force "$container" > /dev/null 2>&1 || true
	rm -rf "$work"
}
trap finish EXIT

fail() {
	echo "FAILED: $*" >&2
	annotate error "The smoke test failed" "$*"
	exit 1
}

for command in docker curl pdftotext pdffonts; do
	command -v "$command" > /dev/null || fail "$command is not installed"
done

# As on Nais: the root filesystem is read-only and only /tmp can be written to, the process has no capabilities, and
# it can't gain privileges
docker run --detach --name "$container" --publish "127.0.0.1:$port:3000" \
	--read-only --tmpfs /tmp:rw,exec,mode=1777,size=512m \
	--cap-drop ALL --security-opt no-new-privileges \
	"$image" > /dev/null

for attempt in $(seq 60); do
	if curl --silent --fail --output /dev/null "$origin/health"; then
		break
	fi
	[ "$attempt" -lt 60 ] || fail "Gotenberg didn't answer /health within 60 seconds"
	sleep 1
done

echo "Gotenberg: $(curl --silent "$origin/version")"
# shellcheck disable=SC2016 # $CHROMIUM_BIN_PATH is the container's variable, so it is expanded there
echo "Chromium: $(docker exec "$container" sh -c '"$CHROMIUM_BIN_PATH" --version' 2> /dev/null || echo 'unknown')"

# The form fields that the viewer sends. Gotenberg's own defaults differ: Letter paper, no backgrounds, and no wait for
# the network to be idle, which can print the page before the font has loaded.
status="$(curl --silent --show-error --output "$work/document.pdf" --write-out '%{http_code}' \
	--form "files=@$root/test/document.html;filename=index.html" \
	--form-string emulatedMediaType=print \
	--form-string paperWidth=8.27in \
	--form-string paperHeight=11.69in \
	--form-string printBackground=true \
	--form-string skipNetworkIdleEvent=false \
	"$origin/forms/chromium/convert/html")"
[ "$status" = 200 ] || fail "Gotenberg answered $status: $(head -c 500 "$work/document.pdf")"
[ "$(head -c 5 "$work/document.pdf")" = '%PDF-' ] || fail "The answer is not a PDF"

text="$(pdftotext "$work/document.pdf" -)"
fonts="$(pdffonts "$work/document.pdf")"

# archive.css prints a closed <details> with its content. That needs print media, and Chromium 131 or later.
grep -q 'Teksten i en lukket details' <<< "$text" ||
	fail "The text of the closed <details> is not in the PDF. The text of the PDF is:"$'\n'"$text"

# CHROMIUM_DISABLE_JAVASCRIPT
if grep -q 'Skriptet har lagt til denne teksten' <<< "$text"; then
	fail "The script in the page ran"
fi

# The page falls back to a monospace font. A monospace font in the PDF means that Chromium didn't load Source Sans 3 from
# cdn.nav.no: CHROMIUM_ALLOW_LIST blocked it, or the page was printed before the font had loaded.
if grep -qi 'mono' <<< "$fonts"; then
	fail "The PDF has a fallback font, so Source Sans 3 was not loaded. The fonts of the PDF are:"$'\n'"$fonts"
fi

echo "OK: a PDF of $(wc -c < "$work/document.pdf" | tr -d ' ') bytes, with the text of the closed <details>, without the"
echo "text of the script, and without the fallback font. Its fonts are:"
echo "$fonts"
