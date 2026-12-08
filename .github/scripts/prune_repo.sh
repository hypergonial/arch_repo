#!/usr/bin/env bash
#
# Remove package(s) from a published pacman repository.
#
# A pacman repository is published as *four* assets: `<name>.db`, `<name>.db.tar.zst`,
# `<name>.files` and `<name>.files.tar.zst`. Pacman downloads `<name>.db`, but
# `repo-add`/`repo-remove` only ever write `<name>.db.tar.zst` and leave
# `<name>.db` as a symlink to it. That is fine while the assets are produced in
# one go, but it means a hand-run prune can easily refresh the `.tar.zst` pair
# and silently leave the `.db`/`.files` pair stale -- and the stale one is the
# one pacman actually reads, so the removed package stays installable.
#
# To avoid depending on which pair happens to be current, this script seeds from
# the `.db`/`.files` assets (falling back to the `.tar.zst` ones), then
# materialises all four as regular files so they are byte-identical pairs.
#
# Usage: prune_repo.sh <package> [<package> ...]
#
# Environment:
#   REPO_URL       Base URL of the repository (the pacman `Server` value).
#   REPO_FILENAME  Basename of the db assets, e.g. `hypergonial`.
#   WORKDIR        Directory to work in. Defaults to a temporary directory.
#
# Writes the filenames of the removed package archives to `$GITHUB_OUTPUT` as
# `removed_assets=<file.pkg.tar.zst>` (one per line) so the caller can delete
# the orphaned release assets too.

set -euo pipefail

: "${REPO_URL:?REPO_URL must be set}"
: "${REPO_FILENAME:?REPO_FILENAME must be set}"

if [ "$#" -eq 0 ]; then
    echo "usage: $(basename "$0") <package> [<package> ...]" >&2
    exit 2
fi

WORKDIR="${WORKDIR:-$(mktemp -d)}"
mkdir -p "$WORKDIR"
cd "$WORKDIR"

DB="${REPO_FILENAME}.db"
DB_ZST="${REPO_FILENAME}.db.tar.zst"
FILES="${REPO_FILENAME}.files"
FILES_ZST="${REPO_FILENAME}.files.tar.zst"

# `curl -f` fails on 404, which is legitimate for a repository that has not
# published this asset yet.
fetch() {
    local asset="$1" dest="$2"
    if curl -sfL -o "$dest" "${REPO_URL}/${asset}"; then
        echo "Downloaded ${asset}"
        return 0
    fi
    rm -f "$dest"
    return 1
}

# Seed from the assets pacman actually reads. Fall back to the `.tar.zst` pair
# only if the `.db`/`.files` pair is missing entirely.
if ! fetch "$DB" "$DB_ZST"; then
    echo "${DB} not found, falling back to ${DB_ZST}"
    if ! fetch "$DB_ZST" "$DB_ZST"; then
        echo "No existing repository database found at ${REPO_URL}" >&2
        exit 1
    fi
fi

if ! fetch "$FILES" "$FILES_ZST"; then
    echo "${FILES} not found, falling back to ${FILES_ZST}"
    fetch "$FILES_ZST" "$FILES_ZST" || true
fi

echo "Database contains: $(tar tf "$DB_ZST" | grep -o '^[^/]*' | sort -u | tr '\n' ' ')"

removed_assets=()

for pkg in "$@"; do
    # %FILENAME% tells us which archive to delete from the release later.
    entry=$(tar tf "$DB_ZST" | grep -o "^${pkg}-[^/]*/desc" | head -n1 || true)

    if [ -n "$entry" ]; then
        file=$(tar xf "$DB_ZST" --to-stdout "$entry" | sed -n '/^%FILENAME%$/{n;p;}')
        if [ -n "$file" ]; then
            echo "Package ${pkg} is published as ${file}"
            removed_assets+=("$file")
        fi
    fi

    echo "Removing ${pkg} from ${DB_ZST}"
    if ! repo-remove "$DB_ZST" "$pkg"; then
        echo "  ${pkg} was not present in the database, continuing"
    fi
done

# `repo-remove` leaves `<name>.db`/`<name>.files` as symlinks and writes `.old`
# backups. Replace the symlinks with real files so every upload is a genuine
# copy, and drop the backups so they cannot be published by accident.
rm -f "$DB" "$FILES" "$DB_ZST.old" "$FILES_ZST.old"
cp "$DB_ZST" "$DB"
[ -f "$FILES_ZST" ] && cp "$FILES_ZST" "$FILES"

echo "Database now contains: $(tar tf "$DB_ZST" | grep -o '^[^/]*' | sort -u | tr '\n' ' ')"

for pkg in "$@"; do
    if tar tf "$DB_ZST" | grep -q "^${pkg}-"; then
        echo "ERROR: ${pkg} is still present in the database" >&2
        exit 1
    fi
done

cmp -s "$DB_ZST" "$DB" || {
    echo "ERROR: ${DB_ZST} and ${DB} differ" >&2
    exit 1
}

if [ -f "$FILES_ZST" ]; then
    cmp -s "$FILES_ZST" "$FILES" || {
        echo "ERROR: ${FILES_ZST} and ${FILES} differ" >&2
        exit 1
    }
fi

echo "All published database assets are consistent:"
for asset in "$DB" "$DB_ZST" "$FILES" "$FILES_ZST"; do
    [ -f "$asset" ] && echo "  ${asset} $(stat -c %s "$asset") bytes"
done

# Consumed by the caller to delete the now-orphaned archives from the release.
: >removed_assets.txt
if [ "${#removed_assets[@]}" -gt 0 ]; then
    printf '%s\n' "${removed_assets[@]}" >removed_assets.txt
    echo "Removed archives: $(tr '\n' ' ' <removed_assets.txt)"
fi
