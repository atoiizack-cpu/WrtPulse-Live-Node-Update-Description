#!/bin/sh
# WrtPulse Live Passwall2 Node Update installer for compatible OpenWrt/JunWRT routers
set -eu

CTRL='/usr/lib/lua/luci/controller/passwall2.lua'
VIEW='/usr/lib/lua/luci/view/passwall2/global/status.htm'
BACKUP_DIR='/root/wrtpulse-live-node'
MARKER='WrtPulse Live Node Update'

fail() { echo "ERROR: $*" >&2; exit 1; }
[ "$(id -u)" = '0' ] || fail 'Run this script as root (SSH: use su - or log in as root).'
[ -f "$CTRL" ] || fail "Passwall2 controller not found: $CTRL"
[ -f "$VIEW" ] || fail "Passwall2 status view not found: $VIEW"

if grep -q "$MARKER" "$CTRL" || grep -q "$MARKER" "$VIEW"; then
    echo 'WrtPulse Live Node Update appears to be installed already.'
    echo 'If you want to reinstall, restore first with: sh /root/wrtpulse-live-node-restore.sh'
    exit 0
fi

# Confirm this controller matches the Passwall2 LuCI structure used by the patch.
grep -q 'function index()' "$CTRL" || fail 'Unsupported Passwall2 controller: function index() not found.'
grep -q 'jsonStringify' "$CTRL" || fail 'Unsupported Passwall2 controller: jsonStringify helper not found.'
grep -q 'http.prepare_content' "$CTRL" || fail 'Unsupported Passwall2 controller: LuCI http helper not found.'

mkdir -p "$BACKUP_DIR"
[ ! -e "$BACKUP_DIR/controller.before" ] || fail "Backup already exists at $BACKUP_DIR; restore or move it before reinstalling."
[ ! -e "$BACKUP_DIR/status.before" ] || fail "Backup already exists at $BACKUP_DIR; restore or move it before reinstalling."
cp -p "$CTRL" "$BACKUP_DIR/controller.before"
cp -p "$VIEW" "$BACKUP_DIR/status.before"

TMP_CTRL="${CTRL}.wrtpulse.tmp"
TMP_VIEW="${VIEW}.wrtpulse.tmp"
trap 'rm -f "$TMP_CTRL" "$TMP_VIEW"' EXIT HUP INT TERM

# Add the endpoint function immediately before index(), then register its route
# immediately inside index(). The marker makes the operation idempotent.
awk '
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
' marker="$MARKER" "$CTRL" > "$TMP_CTRL" || fail 'Could not safely patch controller.'

cat >> "$TMP_VIEW" <<'EOF_JS'
EOF_JS
# Copy the original view, then append the polling script.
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
            const r = await fetch(
                L.url("admin/services/passwall2/get_current_node"),
                {cache: "no-store", credentials: "same-origin"}
            );
            if (!r.ok) return;

            const d = await r.json();
            if (!d.node || !d.name) return;

            select.value = d.node;
            const option = Array.from(select.options).find(o => o.value === d.node);
            if (option) option.textContent = d.name;
            if (label) {
                label.textContent = d.name;
                label.title = d.name;
            }
        } catch (e) {}
    }

    updateNode();
    setInterval(updateNode, 5000);
});
</script>
EOF_JS

# Verify both temp files are non-empty before replacing originals.
[ -s "$TMP_CTRL" ] || fail 'Patched controller is empty.'
[ -s "$TMP_VIEW" ] || fail 'Patched view is empty.'
cp -p "$TMP_CTRL" "$CTRL"
cp -p "$TMP_VIEW" "$VIEW"
rm -f "$TMP_CTRL" "$TMP_VIEW"
trap - EXIT HUP INT TERM

# Save a restore helper alongside the backups.
cat > /root/wrtpulse-live-node-restore.sh <<'EOF_RESTORE'
#!/bin/sh
set -eu
CTRL='/usr/lib/lua/luci/controller/passwall2.lua'
VIEW='/usr/lib/lua/luci/view/passwall2/global/status.htm'
BACKUP_DIR='/root/wrtpulse-live-node'
[ "$(id -u)" = '0' ] || { echo 'Run as root.' >&2; exit 1; }
[ -f "$BACKUP_DIR/controller.before" ] || { echo 'Controller backup missing.' >&2; exit 1; }
[ -f "$BACKUP_DIR/status.before" ] || { echo 'Status view backup missing.' >&2; exit 1; }
cp -p "$BACKUP_DIR/controller.before" "$CTRL"
cp -p "$BACKUP_DIR/status.before" "$VIEW"
rm -f /tmp/luci-indexcache
 echo 'WrtPulse Live Node Update restored to the backed-up original files.'
 echo 'Refresh LuCI in your browser.'
EOF_RESTORE
chmod 700 /root/wrtpulse-live-node-restore.sh
rm -f /tmp/luci-indexcache

echo 'Installation completed.'
echo "Backups: $BACKUP_DIR/controller.before and $BACKUP_DIR/status.before"
echo 'Restore command: sh /root/wrtpulse-live-node-restore.sh'
echo 'Refresh the Passwall2 page in your browser.'
