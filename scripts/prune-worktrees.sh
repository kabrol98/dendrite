#!/bin/sh
# Audits and safely prunes merged, clean stale git worktrees and orphaned per-worktree ios/DerivedData directories.
# Defaults to --dry-run; pass --apply to actually delete eligible items.
set -eu

DRY_RUN=1
CLEAN_CACHES=0
MIN_AGE_HOURS=24
BASE_REF="origin/main"

usage() {
    cat <<'EOF'
Usage: scripts/prune-worktrees.sh [--dry-run | --apply] [--clean-caches] [--min-age-hours <N>] [--base <ref>]

Audits git worktrees and sibling per-worktree ios/DerivedData directories.

Options:
  --dry-run             (default) Print what would be pruned and why, without deleting anything.
  --apply               Delete eligible clean, merged worktrees and orphaned ios/DerivedData dirs.
  --clean-caches        Also audit (and with --apply, delete) gitignored ios/DerivedData and
                        Packages/DendriteCore/.build dirs inside inactive kept worktrees.
  --min-age-hours <N>   Skip any worktree created or touched within the last N hours (default: 24).
                        Prevents pruning freshly created agent worktrees before their first edit.
  --base <ref>          Ref to check merge ancestry against (default: origin/main).
  -h, --help            Show this help message.

Safety guarantees (always enforced):
  - Never touches the current worktree or the main checkout.
  - Never touches the 'main' branch or locked worktrees.
  - Never touches any worktree with staged, unstaged, or untracked changes.
  - Never touches any worktree whose branch/HEAD is not merged into <ref>.
  - Never touches any worktree newer than --min-age-hours (default 24h) or referenced by an active process.
  - Do not run --apply while other agents are actively working in sibling worktrees.
  - For unregistered sibling directories, only removes ios/DerivedData build caches.
EOF
}

while [ "$#" -gt 0 ]; do
    case "$1" in
    --dry-run)
        DRY_RUN=1
        ;;
    --apply)
        DRY_RUN=0
        ;;
    --clean-caches)
        CLEAN_CACHES=1
        ;;
    --min-age-hours)
        shift
        if [ "$#" -eq 0 ] || ! printf '%s' "$1" | grep -Eq '^[0-9]+$'; then
            echo "Error: --min-age-hours requires a non-negative integer." >&2
            exit 2
        fi
        MIN_AGE_HOURS="$1"
        ;;
    --base)
        shift
        if [ "$#" -eq 0 ] || [ -z "$1" ]; then
            echo "Error: --base requires a ref argument." >&2
            exit 2
        fi
        BASE_REF="$1"
        ;;
    -h|--help)
        usage
        exit 0
        ;;
    *)
        echo "Error: unknown argument '$1'." >&2
        usage >&2
        exit 2
        ;;
    esac
    shift
done

canonical_dir() {
    if [ -d "$1" ]; then
        (cd "$1" 2>/dev/null && pwd -P)
    else
        printf '%s\n' "$1"
    fi
}

size_kb() {
    if [ -d "$1" ]; then
        du -sk "$1" 2>/dev/null | awk '{print $1}'
    else
        echo 0
    fi
}

format_kb() {
    awk -v kb="$1" 'BEGIN {
        if (kb >= 1048576) printf "%.2f GiB", kb / 1048576;
        else if (kb >= 1024) printf "%.1f MiB", kb / 1024;
        else printf "%d KiB", kb;
    }'
}

CURRENT_WORKTREE="$(canonical_dir "$(git rev-parse --show-toplevel)")"
if [ -z "$CURRENT_WORKTREE" ]; then
    echo "Error: must be run inside a git repository." >&2
    exit 1
fi

if ! git rev-parse --verify "${BASE_REF}^{commit}" >/dev/null 2>&1; then
    echo "Error: base ref '$BASE_REF' does not resolve to a commit. Run 'git fetch origin main' first." >&2
    exit 1
fi

TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/dendrite-prune-wt.XXXXXX")"
cleanup() { rm -rf "$TMP_DIR"; }
trap cleanup EXIT HUP INT TERM

PORCELAIN_FILE="$TMP_DIR/worktrees.porcelain"
REGISTERED_FILE="$TMP_DIR/registered.txt"
PARENT_DIRS_FILE="$TMP_DIR/parents.txt"

git worktree list --porcelain > "$PORCELAIN_FILE"
: > "$REGISTERED_FILE"
: > "$PARENT_DIRS_FILE"

MAIN_WORKTREE=""
PRUNE_WT_COUNT=0
PRUNE_WT_KB=0
PRUNE_META_COUNT=0
ORPHAN_DD_COUNT=0
ORPHAN_DD_KB=0
CACHE_DIR_COUNT=0
CACHE_DIR_KB=0
KEPT_COUNT=0
NOW_EPOCH="$(date +%s)"
MIN_AGE_SECS=$((MIN_AGE_HOURS * 3600))
ACTIVE_ALL_PS="$(ps -ax -o args= 2>/dev/null || true)"
ACTIVE_BUILD_PS="$(printf '%s\n' "$ACTIVE_ALL_PS" | grep -E 'xcodebuild|swift-(build|test|frontend)|swiftpm-testing-helper' || true)"

mtime_epoch() {
    [ -e "$1" ] || { echo 0; return 0; }
    stat -f %m "$1" 2>/dev/null || stat -c %Y "$1" 2>/dev/null || echo 0
}

is_worktree_recent() {
    [ "$MIN_AGE_SECS" -gt 0 ] || return 1
    wt_r="$1"
    latest=0
    for probe in "$wt_r" "$wt_r/.git"; do
        t="$(mtime_epoch "$probe")"
        [ "$t" -gt "$latest" ] && latest="$t"
    done
    if [ -f "$wt_r/.git" ]; then
        gitdir="$(sed -n 's/^gitdir: //p' "$wt_r/.git" 2>/dev/null | head -n 1)"
        if [ -n "$gitdir" ]; then
            for probe in "$gitdir" "$gitdir/HEAD" "$gitdir/index"; do
                t="$(mtime_epoch "$probe")"
                [ "$t" -gt "$latest" ] && latest="$t"
            done
        fi
    fi
    [ "$latest" -gt 0 ] && [ $((NOW_EPOCH - latest)) -lt "$MIN_AGE_SECS" ]
}

is_worktree_active() {
    printf '%s\n' "$ACTIVE_ALL_PS" | grep -Fq "$1"
}

is_worktree_building() {
    printf '%s\n' "$ACTIVE_BUILD_PS" | grep -Fq "$1"
}

audit_kept_caches() {
    wt_c="$1"
    [ "$CLEAN_CACHES" = 1 ] || return 0
    [ "$wt_c" != "$MAIN_WORKTREE" ] || return 0
    [ "$wt_c" != "$CURRENT_WORKTREE" ] || return 0
    if is_worktree_recent "$wt_c" || is_worktree_active "$wt_c" || is_worktree_building "$wt_c"; then
        echo "[SKIP active/recent build cache] $wt_c"
        return 0
    fi
    for cache_dir in "$wt_c/ios/DerivedData" "$wt_c/Packages/DendriteCore/.build"; do
        if [ -d "$cache_dir" ]; then
            c_kb="$(size_kb "$cache_dir")"
            CACHE_DIR_COUNT=$((CACHE_DIR_COUNT + 1))
            CACHE_DIR_KB=$((CACHE_DIR_KB + c_kb))
            if [ "$DRY_RUN" = 1 ]; then
                echo "[WOULD CLEAN cache] $cache_dir ($(format_kb "$c_kb"))"
            else
                echo "[CLEAN cache] $cache_dir ($(format_kb "$c_kb"))"
                rm -rf "$cache_dir"
            fi
        fi
    done
}

if [ "$DRY_RUN" = 1 ]; then
    echo "Mode: DRY RUN (pass --apply to delete eligible items)"
else
    echo "Mode: APPLY (deleting eligible items)"
fi
echo "Base ref: $BASE_REF"
echo "Current worktree (protected): $CURRENT_WORKTREE"

process_worktree() {
    wt_raw="$1"
    wt_head="$2"
    wt_branch="$3"
    wt_detached="$4"
    wt_locked="$5"
    wt_prunable="$6"

    [ -n "$wt_raw" ] || return 0
    wt_path="$(canonical_dir "$wt_raw")"

    if [ -z "$MAIN_WORKTREE" ]; then
        MAIN_WORKTREE="$wt_path"
        echo "Main checkout   (protected): $MAIN_WORKTREE"
    fi

    printf '%s\n' "$wt_path" >> "$REGISTERED_FILE"

    if [ "$wt_path" != "$MAIN_WORKTREE" ]; then
        dirname "$wt_path" >> "$PARENT_DIRS_FILE"
    fi

    # Always protect main checkout and current worktree.
    if [ "$wt_path" = "$MAIN_WORKTREE" ] || [ "$wt_path" = "$CURRENT_WORKTREE" ]; then
        KEPT_COUNT=$((KEPT_COUNT + 1))
        return 0
    fi

    if [ "$wt_branch" = "refs/heads/main" ]; then
        KEPT_COUNT=$((KEPT_COUNT + 1))
        return 0
    fi

    if [ "$wt_locked" = 1 ]; then
        KEPT_COUNT=$((KEPT_COUNT + 1))
        audit_kept_caches "$wt_path"
        return 0
    fi

    # Handle missing / prunable worktree metadata.
    if [ "$wt_prunable" = 1 ] || [ ! -d "$wt_path" ]; then
        PRUNE_META_COUNT=$((PRUNE_META_COUNT + 1))
        if [ "$DRY_RUN" = 1 ]; then
            echo "[WOULD PRUNE metadata] $wt_path (directory missing or prunable)"
        else
            echo "[PRUNE metadata] $wt_path (directory missing or prunable)"
        fi
        return 0
    fi

    # Never touch a worktree with uncommitted changes or unreadable status.
    if ! status_out="$(git -C "$wt_path" status --porcelain --untracked-files=normal 2>/dev/null)"; then
        KEPT_COUNT=$((KEPT_COUNT + 1))
        audit_kept_caches "$wt_path"
        return 0
    fi
    if [ -n "$status_out" ]; then
        KEPT_COUNT=$((KEPT_COUNT + 1))
        audit_kept_caches "$wt_path"
        return 0
    fi

    # Never prune a worktree that is younger than MIN_AGE_HOURS or referenced by an active process.
    if is_worktree_recent "$wt_path" || is_worktree_active "$wt_path"; then
        KEPT_COUNT=$((KEPT_COUNT + 1))
        audit_kept_caches "$wt_path"
        return 0
    fi

    # Check merge ancestry against BASE_REF.
    label=""
    merged=0
    if [ -n "$wt_branch" ]; then
        short_branch="${wt_branch#refs/heads/}"
        label="branch $short_branch"
        if git merge-base --is-ancestor "$wt_branch" "$BASE_REF" 2>/dev/null; then
            merged=1
        fi
    elif [ "$wt_detached" = 1 ] && [ -n "$wt_head" ]; then
        label="detached HEAD ${wt_head%"${wt_head#???????}"}"
        if git merge-base --is-ancestor "$wt_head" "$BASE_REF" 2>/dev/null; then
            merged=1
        fi
    fi

    if [ "$merged" != 1 ]; then
        KEPT_COUNT=$((KEPT_COUNT + 1))
        audit_kept_caches "$wt_path"
        return 0
    fi

    kb="$(size_kb "$wt_path")"
    dd_note=""
    if [ -d "$wt_path/ios/DerivedData" ]; then
        dd_kb="$(size_kb "$wt_path/ios/DerivedData")"
        dd_note=", includes ios/DerivedData $(format_kb "$dd_kb")"
    fi

    PRUNE_WT_COUNT=$((PRUNE_WT_COUNT + 1))
    PRUNE_WT_KB=$((PRUNE_WT_KB + kb))

    if [ "$DRY_RUN" = 1 ]; then
        echo "[WOULD PRUNE worktree] $wt_path ($label, merged into $BASE_REF, clean, $(format_kb "$kb")${dd_note})"
    else
        echo "[PRUNE worktree] $wt_path ($label, merged into $BASE_REF, clean, $(format_kb "$kb")${dd_note})"
        git worktree remove "$wt_path"
    fi
}

wt_raw=""
wt_head=""
wt_branch=""
wt_detached=0
wt_locked=0
wt_prunable=0

while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in
    "")
        process_worktree "$wt_raw" "$wt_head" "$wt_branch" "$wt_detached" "$wt_locked" "$wt_prunable"
        wt_raw=""
        wt_head=""
        wt_branch=""
        wt_detached=0
        wt_locked=0
        wt_prunable=0
        ;;
    worktree\ *)
        wt_raw="${line#worktree }"
        ;;
    HEAD\ *)
        wt_head="${line#HEAD }"
        ;;
    branch\ *)
        wt_branch="${line#branch }"
        ;;
    detached)
        wt_detached=1
        ;;
    locked|locked\ *)
        wt_locked=1
        ;;
    prunable|prunable\ *)
        wt_prunable=1
        ;;
    esac
done < "$PORCELAIN_FILE"
process_worktree "$wt_raw" "$wt_head" "$wt_branch" "$wt_detached" "$wt_locked" "$wt_prunable"

# Audit unregistered sibling directories under linked worktree parents for orphaned ios/DerivedData caches.
if [ -s "$PARENT_DIRS_FILE" ]; then
    sort -u "$PARENT_DIRS_FILE" | while IFS= read -r parent_dir; do
        [ -d "$parent_dir" ] || continue
        for entry in "$parent_dir"/*; do
            [ -d "$entry" ] || continue
            entry_canon="$(canonical_dir "$entry")"
            if grep -Fxq "$entry_canon" "$REGISTERED_FILE"; then
                continue
            fi
            if [ "$entry_canon" = "$MAIN_WORKTREE" ] || [ "$entry_canon" = "$CURRENT_WORKTREE" ]; then
                continue
            fi
            orphan_dd="$entry_canon/ios/DerivedData"
            if [ -d "$orphan_dd" ]; then
                dd_kb="$(size_kb "$orphan_dd")"
                printf '%s\t%s\n' "$dd_kb" "$orphan_dd" >> "$TMP_DIR/orphan_dd.tsv"
            fi
        done
    done
fi

if [ -f "$TMP_DIR/orphan_dd.tsv" ]; then
    while IFS="$(printf '\t')" read -r dd_kb orphan_dd; do
        [ -n "$orphan_dd" ] || continue
        ORPHAN_DD_COUNT=$((ORPHAN_DD_COUNT + 1))
        ORPHAN_DD_KB=$((ORPHAN_DD_KB + dd_kb))
        if [ "$DRY_RUN" = 1 ]; then
            echo "[WOULD PRUNE orphaned DerivedData] $orphan_dd (parent is not a registered git worktree, $(format_kb "$dd_kb"))"
        else
            echo "[PRUNE orphaned DerivedData] $orphan_dd (parent is not a registered git worktree, $(format_kb "$dd_kb"))"
            rm -rf "$orphan_dd"
        fi
    done < "$TMP_DIR/orphan_dd.tsv"
fi

if [ "$PRUNE_META_COUNT" -gt 0 ] && [ "$DRY_RUN" = 0 ]; then
    git worktree prune
fi

TOTAL_KB=$((PRUNE_WT_KB + ORPHAN_DD_KB + CACHE_DIR_KB))
echo ""
echo "Summary:"
echo "  Kept/protected worktrees:      $KEPT_COUNT"
echo "  Eligible merged worktrees:     $PRUNE_WT_COUNT ($(format_kb "$PRUNE_WT_KB"))"
echo "  Stale worktree metadata:       $PRUNE_META_COUNT"
echo "  Orphaned ios/DerivedData dirs: $ORPHAN_DD_COUNT ($(format_kb "$ORPHAN_DD_KB"))"
if [ "$CLEAN_CACHES" = 1 ]; then
    echo "  Inactive build caches:         $CACHE_DIR_COUNT ($(format_kb "$CACHE_DIR_KB"))"
fi
if [ "$DRY_RUN" = 1 ]; then
    echo "  Total reclaimable space:       $(format_kb "$TOTAL_KB") (dry run; nothing deleted)"
else
    echo "  Total reclaimed space:         $(format_kb "$TOTAL_KB")"
fi
