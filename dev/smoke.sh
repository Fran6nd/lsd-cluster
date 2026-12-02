#!/bin/sh
# dev/smoke.sh -- build the cluster's image and try lsdc on a throwaway cluster
#
#   dev/smoke.sh                    build, then test
#   SKIP_BUILD=1 IMAGE=x dev/smoke.sh     test that image
#   LSD_IMAGE=lsd-docker:rel dev/smoke.sh  instances on a local lsd-docker image, not the published one
#
# A cluster of its own (container and volume lsdc-smoke-<pid>, no port
# published on this host), removed at the end. Its instances are
# unlisted, as every new one is.
set -eu
cd "$(dirname "$0")/.."

IMAGE=${IMAGE:-lsd-cluster:smoke}
C=lsdc-smoke-$$
NEWER=lsdc-smoke-newer:$$
[ -n "${SKIP_BUILD:-}" ] || docker build -q -t "$IMAGE" . >/dev/null

cleanup() { docker rm -f -v "$C" >/dev/null 2>&1 || true; docker volume rm "$C" >/dev/null 2>&1 || true; docker image rm "$NEWER" >/dev/null 2>&1 || true; }
trap cleanup EXIT
trap 'exit 1' INT TERM

fail() { echo "FAILED: $*" >&2; exit 1; }
ok() { echo "ok: $*"; }
lsdc() { docker exec "$C" lsdc "$@"; }
inner() { docker exec "$C" docker "$@"; }
refused() {
	what=$1; shift
	if lsdc "$@" >/dev/null 2>&1; then fail "$what was not refused: lsdc $*"; fi
	ok "refused: $what"
}

docker run -d --name "$C" --privileged -v "$C:/var/lib/docker" \
	-e LSDC_PORTS=32887-32889 ${LSD_IMAGE:+-e LSDC_IMAGE="$LSD_IMAGE"} "$IMAGE" >/dev/null
i=0
until inner info >/dev/null 2>&1; do
	i=$((i + 1)); [ $i -lt 60 ] || fail "the engine did not start"
	sleep 1
done
if [ -n "${LSD_IMAGE:-}" ]; then docker save "$LSD_IMAGE" | docker exec -i "$C" docker load -q >/dev/null; fi

# --- an instance, renamed while it runs
lsdc new one >/dev/null || fail "new one"
lsdc one set masterlist_name "'First'" >/dev/null
was=$(inner inspect -f '{{.Id}} {{.State.StartedAt}}' one)
lsdc rename one two >/dev/null || fail "rename one two"
[ "$(inner inspect -f '{{.Id}} {{.State.StartedAt}}' two)" = "$was" ] || fail "the rename restarted it"
[ "$(lsdc two get masterlist_name)" = First ] || fail "two does not answer with its settings"
lsdc ls | grep -q '^two ' || fail "ls does not list two"
if lsdc ls | grep -q '^one '; then fail "ls still lists one"; fi
lsdc ports | grep -q '^32887  *two$' || fail "ports does not say two"
ok "renamed, still running, its settings and port its own"

# --- the old name is free: another instance with data of its own
lsdc new one >/dev/null || fail "new one, after the rename"
[ "$(lsdc one get masterlist_name)" != First ] || fail "the new one has the renamed one's data"
ok "the old name taken again, on another volume"

refused "a name another instance has" rename two one
refused "its own name" rename two two
refused "no such instance" rename nobody three
refused "a word of lsdc's" rename two ls
refused "a badly formed name" rename two 'Two!'
refused "a name an update uses" rename two one-old

# --- what reaches the data by volume: moved while stopped, then removed
lsdc stop two >/dev/null
lsdc rename two three >/dev/null || fail "rename, stopped"
[ "$(inner inspect -f '{{.State.Running}}' three)" = false ] || fail "the rename started it"
lsdc port three 32889 >/dev/null || fail "port, stopped and renamed"
[ "$(lsdc three get port)" = 32889 ] || fail "three's settings do not name its port"
[ "$(lsdc three get masterlist_name)" = First ] || fail "three lost its settings"
ok "a renamed instance moved to another port while stopped"

volume=$(inner inspect -f '{{range .Mounts}}{{if eq .Destination "/data"}}{{.Name}}{{end}}{{end}}' three)
lsdc rm three >/dev/null || fail "rm three"
if inner volume inspect "$volume" >/dev/null 2>&1; then fail "rm kept three's volume $volume"; fi
lsdc one status | grep -q 'server: *running' || fail "rm of three touched one"
lsdc rm one --keep-data | grep -q 'is kept' || fail "rm --keep-data"
refused "a new instance over kept data" new one-2
ok "removed with its own volume, the other untouched"

# --- lsdc replaced by a newer image's, nothing recreated
lsdc new still >/dev/null || fail "new still"
was=$(inner inspect -f '{{.State.StartedAt}}' still)
printf 'FROM %s\nRUN echo 9999.1 >/usr/local/share/lsd-cluster/VERSION && echo "# newer" >>/usr/local/bin/lsdc\n' "$IMAGE" \
	| docker build -q -t "$NEWER" - >/dev/null
docker save "$NEWER" | docker exec -i "$C" docker load -q >/dev/null
self_update() { docker exec -e LSDC_SELF_IMAGE="$NEWER" "$C" lsdc self-update; }
self_update 2>/dev/null | grep -q -- '-> 9999.1$' || fail "self-update"
[ "$(lsdc version)" = 9999.1 ] || fail "self-update: version says $(lsdc version)"
lsdc ls | grep -q '^still ' || fail "the new lsdc does not run"
[ "$(inner inspect -f '{{.State.StartedAt}}' still)" = "$was" ] || fail "self-update restarted an instance"
docker save "$NEWER" | docker exec -i "$C" docker load -q >/dev/null
self_update 2>/dev/null | grep -q '^already the newest' || fail "self-update, a second time"
ok "lsdc updated itself, the instance running on"

echo "SMOKE OK"
