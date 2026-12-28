WrtPulse Live Passwall2 Node Update

Installer untuk mengaktifkan Live Node Update pada halaman LuCI Passwall2.

Features

- Update nama node secara automatik setiap 5 saat.
- Integrasi dengan aplikasi WrtPulse.
- Backup fail asal sebelum pemasangan.
- Restore untuk kembali kepada fail asal.
- Pemeriksaan keserasian sebelum pemasangan.

Installation

Jalankan arahan berikut melalui SSH sebagai root:

wget -O /tmp/wrtpulse-install.sh https://raw.githubusercontent.com/atoiizack-cpu/WrtPulse-Live-Node-Update-Description/main/wrtpulse-live-node-installer-v2.sh && sh /tmp/wrtpulse-install.sh

Restore / Uninstall

sh /root/wrtpulse-live-node-restore.sh

Compatibility

Direka untuk OpenWrt / JunWRT dengan struktur LuCI Passwall2 yang serasi.

Pemasangan sebenar perlu diuji pada setiap versi firmware.

Project

GitHub: https://github.com/atoiizack-cpu/WrtPulse-Live-Node-Update-Description
