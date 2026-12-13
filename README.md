# Sela

Sela menampilkan musik, timer, kalender, dan status aktivitas AI di sekitar notch Mac. Sela juga punya riwayat clipboard dan rak sementara untuk file.

## Instalasi

Butuh Mac dengan Apple silicon dan macOS 14 Sonoma atau lebih baru.

1. Buka [GitHub Releases](https://github.com/Widyasa/Sela/releases/latest) dan unduh file `.dmg` dari bagian **Assets**.
2. Buka DMG, lalu seret `Sela.app` ke folder **Applications**. Jika sedang memperbarui Sela, tutup app lama lewat menu bar sebelum menggantinya.
3. Buka **Applications → Sela**. Setelah berjalan, Sela tampil di menu bar. Kamu bisa mengeluarkan disk image dari Finder.

Build ini belum dinotariskan oleh Apple. Jika macOS menolak membukanya dan kamu memercayai sumber unduhannya, buka **System Settings → Privacy & Security → Open Anyway** setelah mencoba membuka Sela. [Panduan Apple](https://support.apple.com/en-us/102445)

## Build dari source

Clone repo, buka `MacNotch.xcodeproj` di Xcode, lalu pilih scheme **MacNotch** dan tujuan **My Mac**. Build rilis ini diverifikasi dengan Xcode 27.2. Untuk build Release dari Terminal, jalankan perintah berikut di root repo.

```sh
git clone https://github.com/Widyasa/Sela.git
cd Sela
xcodebuild -project MacNotch.xcodeproj -scheme MacNotch \
  -configuration Release -destination 'generic/platform=macOS' \
  -derivedDataPath build ARCHS=arm64 build
```

Hasil build ada di `build/Build/Products/Release/Sela.app`.

## Panel

Hover di dekat notch atau klik bagian tengah untuk membuka panel. Dashboard menampilkan musik yang sedang diputar, kalender bulanan dengan agenda tanggal yang dipilih, dan item clipboard terbaru dalam tiga kolom. Panel menutup saat kursor meninggalkan panel dan tombol aktivitas. Kamu juga bisa membukanya lewat Open Sela di menu bar. Aktivitas lain muncul sebagai tombol di luar panel. Klik tombol untuk mengganti aktivitas yang tampil. Badge selesai Codex tampil selama 8 detik di notch. Badge selesai untuk aktivitas AI lain tampil selama 4,5 detik. Settings bisa mengatur urutan dan visibilitas tab, sisi tombol aktivitas, dan tampilan saat fullscreen.

Dock ikon di bawah panel membuka tiap alat. Arahkan kursor ke ikon untuk melihat namanya. Di **Settings → Dashboard widgets**, pilih hingga tiga widget dari alat yang tampil di dock. Setelan urutan ikon juga mengatur urutan widget.

Saat dibuka pertama kali dari Applications, Sela mendaftarkan diri agar muncul kembali setelah login. Pengaturan ini bisa diubah dari **Settings → Open at Login**. Jika macOS meminta persetujuan, klik **Open Login Items…**.

## Sambungkan fitur

- **Timer** — Buat Shortcut bernama **Mac Notch Timer** dengan aksi **Start Timer**. Pilih **Shortcut Input** sebagai Duration dan **seconds** sebagai satuan. Setelah disiapkan, masukkan durasi di tab Timer lalu pilih **Start in Clock**. Beri Sela izin Accessibility agar countdown terhubung ke timer dari Mac Notch, Clock, atau Siri. Sela membaca countdown dari menu bar dan jendela Clock saat tersedia. Gunakan **Pause**, **Resume**, dan **Stop** di tab Timer untuk mengontrol timer Clock dari Sela.
- **Codex dan Work di aplikasi ChatGPT Mac** — Sela membaca status mulai, selesai, dan batal dari file sesi lokal. Aktivitas ini dapat tampil tanpa Accessibility atau pemasangan hook untuk desktop.
- **ChatGPT Chat** — Buka tab **AI** dan pilih **Connect ChatGPT**. Sela akan meminta Accessibility jika diperlukan. Sela membaca label kontrol untuk menilai aktivitas. Jika aktivitas berhenti tanpa event akhir yang terverifikasi, status tampil sebagai belum tersedia.
- **Limit Codex** — Buka **AI → Usage** untuk melihat persentase sisa dan waktu reset yang dilaporkan Codex. Panel memakai akun yang sudah masuk di Codex, menyimpan bacaan terakhir selama app berjalan, dan bisa diperbarui lewat **Refresh**.
- **Claude dan Cursor desktop** — Sela membaca indikator antarmuka saat Accessibility aktif. Tanda selesai berasal dari event penyedia yang mengonfirmasi hasil.
- **Hook Cursor, Codex, dan Claude Code** — Pilih AI → Set up local hooks dan tambahkan penyedia yang dipakai. Pengaturan yang ada dipertahankan dan tersimpan salinan cadangan sebelum perubahan pertama. Mulai sesi baru setelah memasang. Codex dapat meminta review dan persetujuan hook. Jika Sela.app dipindahkan, jalankan pemasangan ulang agar path hook sesuai.
- **Apple Music dan Spotify** — Saat Music menjadi aktivitas utama, island menampilkan judul dan cover lagu. Di tab Music, pilih pemutar dan klik Connect untuk mengaktifkan kontrol playback dan membaca cover. macOS akan meminta Automation jika diperlukan. Saat artwork Apple Music belum tersedia dari pemutar, Sela mencari judul, artis, dan album di katalog Apple untuk memuat cover yang cocok. Dashboard menampilkan lirik di bawah kontrol musik. Tab Music juga punya tombol Lyrics. Sela mencari lirik melalui LRCLIB dengan judul dan artis. Sinkronisasi tersedia jika data berisi timestamp.
- **YouTube Music** — Pilih YouTube Music di tab Music, lalu klik Set up Chrome. Finder akan menampilkan folder ChromeMusic. Di chrome://extensions, aktifkan Developer mode dan pilih Load unpacked untuk folder tersebut. Buka ulang music.youtube.com atau web app-nya. Jika Sela.app dipindahkan, jalankan Set up Chrome lagi untuk memperbarui path.
- **Calendar** — Klik Connect Calendar untuk menampilkan agenda macOS. Pilih tanggal pada grid untuk melihat agenda hari itu.
- **Clipboard** — Aktifkan Clipboard history, lalu salin teks, link atau screenshot ke clipboard. Gunakan filter atau pencarian, lalu klik hasil untuk menyalin kembali. Riwayat menyimpan hingga 50 item selama 24 jam dan hingga 20 item yang dipin sampai dilepas atau dihapus. Saat aktif, app mengecek clipboard setiap 125 ms. Salinan yang langsung tertimpa sebelum sempat dibaca masih bisa terlewat. Untuk langsung menyalin screenshot area, gunakan Control–Shift–Command–4.
- **Files** — Drag file ke notch untuk membuka rak. Drag kartu ke tujuan untuk mengirim salinan, atau gunakan aksi Finder dan menu Share macOS. Tombol hapus di rak hanya menghapus referensi atau salinan yang dibuat app.
- **Notes** — Buat dan cari catatan teks langsung dari notch. Catatan disimpan otomatis di Mac.
- **Pomodoro** — Mulai sesi Focus atau Break dari 1 sampai 480 menit. Hitung mundur tetap tampil di notch saat panel tertutup. Sesi tersedia lagi setelah Sela dibuka ulang.

## Uji event AI lokal

Jika app berjalan, terminal di folder yang memuat Sela.app bisa mengirim event uji berikut.

    printf '%s\n' '{"conversation_id":"demo"}' | ./Sela.app/Contents/MacOS/Sela hook cursor beforeSubmitPrompt
    printf '%s\n' '{"conversation_id":"demo","status":"completed"}' | ./Sela.app/Contents/MacOS/Sela hook cursor stop

Event berisi status dan ID sesi. Hook tidak menyimpan isi prompt atau jawaban.
