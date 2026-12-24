# Sela

Sela menampilkan musik, timer, kalender, dan status aktivitas AI di sekitar notch Mac. Sela juga punya riwayat clipboard dan rak sementara untuk file.

## Instalasi

Butuh Mac dengan Apple silicon dan macOS 14 Sonoma atau lebih baru.

1. Buka [GitHub Releases](https://github.com/Widyasa/Sela/releases/latest) dan unduh file `.dmg` dari bagian **Assets**.
2. Buka DMG, lalu seret `Sela.app` ke folder **Applications**. Jika sedang memperbarui Sela, tutup app lama lewat menu bar sebelum menggantinya.
3. Buka **Applications → Sela**. Setelah berjalan, Sela tampil di menu bar. Kamu bisa mengeluarkan disk image dari Finder.

DMG di GitHub memakai tanda tangan ad hoc dan belum dinotariskan oleh Apple. Saat memperbarui Sela, macOS bisa meminta izin Kalender lagi. Jika macOS menolak membukanya dan kamu memercayai sumber unduhannya, buka **System Settings → Privacy & Security → Open Anyway** setelah mencoba membuka Sela. [Panduan Apple](https://support.apple.com/en-us/102445)

## Build dari source

Clone repo, buka `MacNotch.xcodeproj` di Xcode, lalu pilih scheme **MacNotch** dan tujuan **My Mac**. Build rilis ini diverifikasi dengan Xcode 27.3. Untuk build Release dari Terminal, jalankan perintah berikut di root repo.

```sh
git clone https://github.com/Widyasa/Sela.git
cd Sela
xcodebuild -project MacNotch.xcodeproj -scheme MacNotch \
  -configuration Release -destination 'generic/platform=macOS' \
  -derivedDataPath build ARCHS=arm64 build
```

Hasil build ada di `build/Build/Products/Release/Sela.app`.

### Menjaga izin saat memperbarui build lokal

Jika kamu rutin membangun Sela di Mac yang sama, gunakan satu identitas penandatanganan di Keychain untuk setiap build. Jalankan `security find-identity -p codesigning` untuk melihat identitas yang tersedia. Buat `Signing.local.xcconfig` di samping `Signing.xcconfig`, lalu ganti `FINGERPRINT` dengan 40 karakter yang tercantum di sebelah nama sertifikat pilihanmu.

```xcconfig
CODE_SIGN_STYLE = Manual
CODE_SIGN_IDENTITY = FINGERPRINT
```

Xcode membaca file lokal ini untuk Debug dan Release. Git mengabaikannya. Saat pertama beralih, klik **Connect Calendar** dan beri izin di macOS. Untuk pembaruan berikutnya, gunakan kembali identitas yang sama dan pertahankan ID aplikasi. Mengganti build lokal dengan DMG publik dapat memicu permintaan izin lagi. [Cara macOS mengenali aplikasi](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements/)

## Panel

Hover di dekat notch atau klik bagian tengah untuk membuka panel. Dashboard menyediakan musik yang sedang diputar, kalender bulanan dengan agenda tanggal yang dipilih, clipboard terbaru, dan To-do. Saat notch tertutup, aktivitas utama menampilkan cover lagu atau ikon AI di kiri dan indikator pemutaran atau loading di kanan. Aktivitas kedua tampil sebagai ikon kecil di ujung kiri island. Panel menutup saat kursor meninggalkan panel dan tombol aktivitas. Kamu juga bisa membukanya lewat Open Sela di menu bar. Badge selesai Codex tampil selama 8 detik di notch. Badge selesai untuk aktivitas AI lain tampil selama 4,5 detik. Settings bisa mengatur urutan dan visibilitas tab, sisi tombol aktivitas tambahan, dan tampilan saat fullscreen.

Dock di bawah panel memakai ikon monokrom [Lucide](https://lucide.dev/icons/) dengan [lisensi yang disertakan](Icons/LICENSE.txt). Arahkan kursor ke ikon untuk melihat namanya. Di **Settings → Layout**, pilih tampilan yang kamu inginkan.

- **Floating** menampilkan To-do, Clipboard, dan Files di bawah layar saat Dashboard terbuka. Geser dengan dua jari atau klik panah untuk melihat halaman berikutnya. Klik kaca pembesar untuk mencari langsung di Clipboard atau Files tanpa berpindah tab. Buka tab Clipboard, Files, To-do, atau Notes untuk mendapatkan ruang kerja yang lebih besar.
- **All in Notch** menyatukan widget di notch. Kamu juga bisa menggeser dan mencari di widget Clipboard pada mode ini.

Di **Settings → General → Dashboard widgets**, pilih hingga empat widget dari alat yang tampil di dock. Di mode Floating, **Show Files below the dashboard** mengatur tambahan Files secara terpisah. Saat panel terbuka, desktop di belakangnya sedikit diredupkan dan tetap menerima klik.

Saat dibuka pertama kali dari Applications, Sela mendaftarkan diri agar muncul kembali setelah login. Pengaturan ini bisa diubah dari **Settings → Open at Login**. Jika macOS meminta persetujuan, klik **Open Login Items…**.

## Sambungkan fitur

- **Timer** — Buat Shortcut bernama **Mac Notch Timer** dengan aksi **Start Timer**. Pilih **Shortcut Input** sebagai Duration dan **seconds** sebagai satuan. Setelah disiapkan, masukkan durasi di tab Timer lalu pilih **Start in Clock**. Beri Sela izin Accessibility agar countdown terhubung ke timer dari Mac Notch, Clock, atau Siri. Sela membaca countdown dari menu bar dan jendela Clock saat tersedia. Gunakan **Pause**, **Resume**, dan **Stop** di tab Timer untuk mengontrol timer Clock dari Sela.
- **Codex dan Work di aplikasi ChatGPT Mac** — Sela membaca status mulai, selesai, dan batal dari file sesi lokal. Aktivitas ini dapat tampil tanpa Accessibility atau pemasangan hook untuk desktop.
- **ChatGPT Chat** — Buka tab **AI** dan pilih **Connect ChatGPT**. Sela akan meminta Accessibility jika diperlukan. Sela membaca label kontrol untuk menilai aktivitas. Jika aktivitas berhenti tanpa event akhir yang terverifikasi, status tampil sebagai belum tersedia.
- **Limit Codex** — Buka **AI → Usage** untuk melihat persentase sisa dan waktu reset yang dilaporkan Codex. Panel memakai akun yang sudah masuk di Codex, menyimpan bacaan terakhir selama app berjalan, dan bisa diperbarui lewat **Refresh**.
- **Claude dan Cursor desktop** — Sela membaca indikator antarmuka saat Accessibility aktif. Tanda selesai berasal dari event penyedia yang mengonfirmasi hasil.
- **Hook Cursor, Codex, dan Claude Code** — Pilih AI → Set up local hooks dan tambahkan penyedia yang dipakai. Pengaturan yang ada dipertahankan dan tersimpan salinan cadangan sebelum perubahan pertama. Mulai sesi baru setelah memasang. Codex dapat meminta review dan persetujuan hook. Jika Sela.app dipindahkan, jalankan pemasangan ulang agar path hook sesuai.
- **Apple Music dan Spotify** — Saat Music menjadi aktivitas utama, island menampilkan cover dan indikator pemutaran. Di **Settings → Music**, pilih dan sambungkan pemutar untuk mengaktifkan kontrol playback dan membaca cover. macOS akan meminta Automation jika diperlukan. Saat artwork Apple Music belum tersedia dari pemutar, Sela mencari judul, artis, dan album di katalog Apple untuk memuat cover yang cocok. Tab Music menampilkan lirik dari LRCLIB dan menyinkronkannya jika tersedia timestamp.
- **YouTube Music** — Pilih YouTube Music di tab Music, lalu klik Set up Chrome. Finder akan menampilkan folder ChromeMusic. Di chrome://extensions, aktifkan Developer mode dan pilih Load unpacked untuk folder tersebut. Buka ulang music.youtube.com atau web app-nya. Jika Sela.app dipindahkan, jalankan Set up Chrome lagi untuk memperbarui path.
- **Calendar** — Klik Connect Calendar untuk menampilkan agenda macOS. Sela otomatis memilih hari ini saat panel dibuka atau hari berganti. Klik tanggal lain untuk melihat agendanya. Angka Sabtu dan Minggu tampil abu-abu.
- **Clipboard** — Aktifkan Clipboard history, lalu salin teks, link atau screenshot ke clipboard. Gunakan filter atau pencarian, lalu klik hasil untuk menyalin kembali. Riwayat menyimpan hingga 50 item selama 24 jam dan hingga 20 item yang dipin sampai dilepas atau dihapus. Saat aktif, app mengecek clipboard setiap 125 ms. Salinan yang langsung tertimpa sebelum sempat dibaca masih bisa terlewat. Untuk langsung menyalin screenshot area, gunakan Control–Shift–Command–4.
- **Files** — Seret file ke notch atau langsung ke rak di bawah layar. Cari nama atau ekstensi file di rak maupun tab Files. Seret kartu ke tujuan untuk mengirim salinan, atau gunakan aksi Finder dan menu Share macOS. Tombol hapus di rak hanya menghapus referensi atau salinan yang dibuat app.
- **Notes** — Cari dan pilih catatan di daftar sebelah kiri, lalu edit di sebelah kanan. Catatan disimpan otomatis di Mac.
- **Teleprompter** — Klik ikon **Teleprompter** di dock bawah notch atau pilih **Teleprompter…** dari menu bar Sela. Tempel naskah atau klik **Import .txt**, lalu klik **Start reading**. Seret bagian atas panel untuk memindahkannya atau tarik salah satu dari empat pojok untuk mengubah ukuran. Sela menyimpan posisi dan ukuran terakhir. Klik ikon pengaturan di panel untuk mengatur transparansi latar, ukuran panel, dan ukuran teks. Draf terakhir tersimpan di Mac. Geser **Speed** atau klik dan tahan **−** atau **+** untuk mengubah kecepatan 5 pt/s per langkah. Gulir dengan mouse atau trackpad untuk mengulang bagian yang terlewat. Jika teks sedang berjalan, gulir otomatis berlanjut 0,8 detik setelah guliran terakhir. Jika dijeda, teks tetap berhenti. Klik panah melingkar untuk kembali ke awal atau tekan **Control–Shift–P** untuk menjeda dan melanjutkan. Editor dan panel baca dikecualikan dari capture pada konfigurasi macOS dan Discord yang diuji. Setelah mengganti versi macOS atau aplikasi perekam, cek hasilnya dengan naskah dummy sebelum memakai naskah pribadi.
- **Pomodoro** — Mulai sesi Focus atau Break dari 1 sampai 480 menit. Hitung mundur tetap tampil di notch saat panel tertutup. Sesi tersedia lagi setelah Sela dibuka ulang.
- **To-do** — Tambah tugas dengan tanggal opsional dan gunakan filter Today, All, atau Completed. Tugas disimpan di Mac dan bisa dicentang dari dashboard. Untuk sinkronisasi dua arah, klik **Sync Reminders** dan izinkan akses saat macOS meminta. Sela membuat daftar **Sela** di akun default Apple Reminders dan menyalin tugas yang sudah ada ke sana. Penambahan, perubahan judul dan tanggal, status selesai, serta penghapusan berlaku di kedua aplikasi. Daftar lain tetap terpisah. Jika akses dicabut, perubahan tetap tersimpan lokal dan bisa disinkronkan lagi saat akses dipulihkan.
- **Favorite dan Like** — Ikon bintang mengatur Favorite di Apple Music. Untuk ikon hati Spotify, buat aplikasi di [Spotify Developer Dashboard](https://developer.spotify.com/dashboard), daftarkan redirect URI `http://127.0.0.1:53682/sela-spotify`, lalu masukkan Client ID di **Settings → Music** saat Spotify dipilih. Login dan izin diselesaikan di browser. Pengaturan Music juga menentukan apakah lirik langsung terbuka dan apakah tombol Favorite atau Like ditampilkan.

## Uji event AI lokal

Jika app berjalan, terminal di folder yang memuat Sela.app bisa mengirim event uji berikut.

    printf '%s\n' '{"conversation_id":"demo"}' | ./Sela.app/Contents/MacOS/Sela hook cursor beforeSubmitPrompt
    printf '%s\n' '{"conversation_id":"demo","status":"completed"}' | ./Sela.app/Contents/MacOS/Sela hook cursor stop

Event berisi status dan ID sesi. Hook tidak menyimpan isi prompt atau jawaban.
