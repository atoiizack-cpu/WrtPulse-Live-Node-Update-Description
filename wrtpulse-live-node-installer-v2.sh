#!/bin/sh
# WrtPulse Live Passwall2 Node Update installer
# Compatible only with LuCI Passwall2 layouts matching the checked anchors below.
set -eu

CTRL='/usr/lib/lua/luci/controller/passwall2.lua'
VIEW='/usr/lib/lua/luci/view/passwall2/global/status.htm'
BACKUP_DIR='/root/wrtpulse-live-node'
RESTORE='/root/wrtpulse-live-node-restore.sh'
MARKER='WrtPulse Live Node Update'
TMP_CTRL="${CTRL}.wrtpulse.tmp"
TMP_VIEW="${VIEW}.wrtpulse.tmp"
CTRL_INSTALLED=0
VIEW_INSTALLED=0

fail() { echo "ERROR: $*" >&2; exit 1; }
cleanup() {
    rm -f "$TMP_CTRL" "$TMP_VIEW"
}
rollback() {
    rc=$?
    if [ "$rc" -ne 0 ]; then
        echo "Installation failed; attempting automatic rollback..." >&2
        if [ "$CTRL_INSTALLED" -eq 1 ] && [ -f "$BACKUP_DIR/controller.before" ]; then
            cp -p "$BACKUP_DIR/controller.before" "$CTRL" || true
        fi
        if [ "$VIEW_INSTALLED" -eq 1 ] && [ -f "$BACKUP_DIR/status.before" ]; then
            cp -p "$BACKUP_DIR/status.before" "$VIEW" || true
        fi
        rm -f /tmp/luci-indexcache
        echo "Rollback attempted. Original backups are in $BACKUP_DIR." >&2
    fi
    cleanup
    exit "$rc"
}
trap rollback EXIT
trap 'exit 1' HUP INT TERM

[ "$(id -u)" = '0' ] || fail 'Run as root (SSH as root, or use su -).'
[ -f "$CTRL" ] || fail "Passwall2 controller not found: $CTRL"
[ -f "$VIEW" ] || fail "Passwall2 status view not found: $VIEW"

if grep -q "$MARKER" "$CTRL" || grep -q "$MARKER" "$VIEW"; then
    fail 'WrtPulse patch marker already exists. Use the restore script before reinstalling.'
fi

# Check the exact controller structure used by the tested patch.
[ "$(grep -c 'function index()' "$CTRL" || true)" -eq 1 ] ||
    fail 'Unsupported controller: expected exactly one function index().'
grep -q 'jsonStringify' "$CTRL" || fail 'Unsupported controller: jsonStringify helper not found.'
grep -q 'http.prepare_content' "$CTRL" || fail 'Unsupported controller: LuCI http helper not found.'
grep -q 'entry({"admin", "services", appname' "$CTRL" ||
    fail 'Unsupported controller: expected Passwall2 LuCI route registration not found.'
grep -q 'select.cbi-input-select' "$VIEW" ||
    fail 'Unsupported status view: expected Passwall2 node selector markup not found.'
grep -q 'lv-dropdown-label' "$VIEW" ||
    fail 'Unsupported status view: expected visible custom node label not found.'

[ ! -e "$BACKUP_DIR" ] ||
    fail "Backup directory already exists: $BACKUP_DIR. Restore/remove the previous installation first."
mkdir -p "$BACKUP_DIR"
cp -p "$CTRL" "$BACKUP_DIR/controller.before"
cp -p "$VIEW" "$BACKUP_DIR/status.before"

# Create the restore helper BEFORE changing either live file.
cat > "$RESTORE" <<'EOF_RESTORE'
#!/bin/sh
set -eu
CTRL='/usr/lib/lua/luci/controller/passwall2.lua'
VIEW='/usr/lib/lua/luci/view/passwall2/global/status.htm'
BACKUP_DIR='/root/wrtpulse-live-node'
[ "$(id -u)" = '0' ] || { echo 'Run as root.' >&2; exit 1; }
[ -f "$BACKUP_DIR/controller.before" ] || { echo 'Controller backup missing.' >&2; exit 1; }
[ -f "$BACKUP_DIR/status.before" ] || { echo 'Status view backup missing.' >&2; exit 1; }
cp -p "$BACKUP_DIR/controller.before" "${CTRL}.wrtpulse.restore"
cp -p "$BACKUP_DIR/status.before" "${VIEW}.wrtpulse.restore"
mv -f "${CTRL}.wrtpulse.restore" "$CTRL"
mv -f "${VIEW}.wrtpulse.restore" "$VIEW"
rm -f /tmp/luci-indexcache
echo 'WrtPulse Live Node Update has been restored from the original backups.'
echo 'Refresh the LuCI Passwall2 page in your browser.'
EOF_RESTORE
chmod 700 "$RESTORE"

# Build the controller in a temporary file. Refuse if the expected anchor is absent.
awk -v marker="$MARKER" '
  /function index\(\)/ && !done {
    print "-- " marker
    print "function get_current_node()"
    print "    local api = require \"luci.passwall2.api\""
    print "    local uci = api.uci"
    print "    local id = uci:get(api.appname, \"@global[0]\", \"node\") or \"\""
    print "    local name = id ~= \"\" and uci:get(api.appname, id, \"remarks\") or \"\""
    print "    http.prepare_content(\"application/json\")"
    print "    http.write(jsonStringify({node=id, name=name or \"\"}))"
    print "end"
    print ""
    print $0
    print "    -- " marker " endpoint"
    print "    entry({\"admin\", \"services\", appname, \"get_current_node\"}, call(\"get_current_node\")).leaf = true"
    done=1
    next
  }
  { print }
  END { if (!done) exit 2 }
' "$CTRL" > "$TMP_CTRL" || fail 'Could not safely patch the controller.'

# Copy original view, then append the browser-side polling code.
cat "$VIEW" > "$TMP_VIEW"
cat >> "$TMP_VIEW" <<'EOF_JS'

<!-- WrtPulse Live Node Update -->
<script>
window.addEventListener("load", function () {
    const select = document.querySelector('select.cbi-input-select[name$=".node"]');
    if (!select || typeof L === "undefined") return;

    const label = document.getElementById(select.id + ".label");

    async function updateNode() {
        try {
            const response = await fetch(
                L.url("admin/services/passwall2/get_current_node"),
                {cache: "no-store", credentials: "same-origin"}
            );
            if (!response.ok) return;

            const data = await response.json();
            if (!data.node || !data.name) return;

            select.value = data.node;
            const option = Array.from(select.options).find(item => item.value === data.node);
            if (option) option.textContent = data.name;
            if (label) {
                label.textContent = data.name;
                label.title = data.name;
            }
        } catch (error) {
            // Keep the existing LuCI display if the endpoint is temporarily unavailable.
        }
    }

    updateNode();
    window.setInterval(updateNode, 5000);
});
</script>
EOF_JS

[ -s "$TMP_CTRL" ] || fail 'Patched controller is empty.'
[ -s "$TMP_VIEW" ] || fail 'Patched status view is empty.'
grep -q "$MARKER" "$TMP_CTRL" || fail 'Controller patch verification failed.'
grep -q "$MARKER" "$TMP_VIEW" || fail 'Status view patch verification failed.'

# If Lua compiler is available, validate the generated controller before installation.
if command -v luac >/dev/null 2>&1; then
    luac -p "$TMP_CTRL" || fail 'Generated controller failed Lua syntax validation.'
elif command -v lua >/dev/null 2>&1; then
    lua -e 'assert(loadfile(arg[1]))' "$TMP_CTRL" || fail 'Generated controller failed Lua syntax validation.'
fi

# Install each file; the EXIT trap restores any file already replaced if a later step fails.
cp -p "$TMP_CTRL" "${CTRL}.wrtpulse.new"
cp -p "$TMP_VIEW" "${VIEW}.wrtpulse.new"
mv -f "${CTRL}.wrtpulse.new" "$CTRL"
CTRL_INSTALLED=1
mv -f "${VIEW}.wrtpulse.new" "$VIEW"
VIEW_INSTALLED=1

rm -f /tmp/luci-indexcache
trap - EXIT HUP INT TERM
cleanup

echo 'WrtPulse Live Node Update installed successfully.'
echo "Original backups: $BACKUP_DIR/"
echo "Restore command: sh $RESTORE"
echo 'Refresh the LuCI Passwall2 page in your browser.'
