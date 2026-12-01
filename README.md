<p align="center">
  <img src="docs/icon.png" width="128" alt="Nabız">
</p>

<h1 align="center">Nabız</h1>

<p align="center">
  Mac'inin nabzını menü çubuğundan tutan, hafif ve yerli (native) bir sistem izleyici.<br>
  <sub>A lightweight native macOS menu bar system monitor — SwiftUI, no dependencies.</sub>
</p>

<p align="center">
  <img src="docs/panel-dark.png" width="384" alt="Nabız — koyu tema">
  &nbsp;&nbsp;
  <img src="docs/panel-light.png" width="384" alt="Nabız — açık tema">
</p>

## Ne yapar?

Mac yavaşladığında “neden?” sorusunun cevabını tek bakışta verir.

- **Durum özeti:** “Her şey yolunda”, “Bellek sıkışık”, “İşlemci zorlanıyor”… Sorunu ve suçluyu adıyla söyler, tek tıkla kapatma imkânı sunar.
- **İşlemci & bellek:** Anlık değerler, son 2 dakikanın grafiği, kullanıcı/sistem ayrımı, swap ve bellek baskısı.
- **Bellek dağılımı:** Uygulama, sabit (wired), sıkıştırılmış, önbellek ve boş bellek tek çubukta.
- **Disk, ağ, pil, sıcaklık:** Boş alan, anlık indirme/yükleme hızı, pil durumu ve kalan süre, termal durum.
- **En çok kullananlar:** İşlemciye veya belleğe göre sıralı. Yardımcı işlemler uygulamasının altında toplanır (ör. Brave'in 13 işlemi tek satır). Üzerine gel → ✕ → “Emin misin?” ile güvenle kapat.
- **Bildirimler:** Kritik bir durum 1 dakikadan uzun sürerse uyarır (aynı konu için en fazla 15 dakikada bir).
- **Menü çubuğu ikonu:** İşlemci ve bellek için iki mini çubuk; sorun olunca renklenir.
- **Çentik dostu:** İkon çentiğin arkasında kalırsa Nabız'ı Spotlight'tan açman yeterli, panel yüzen bir pencerede açılır.

Kendisi çok hafiftir: boştayken ~%1–3 CPU, ~40 MB bellek.

## Kurulum

Gereksinimler: macOS 14+, Xcode (veya Swift 5.9+ komut satırı araçları).

```sh
git clone https://github.com/erkanzsy/nabiz.git
cd nabiz
./scripts/build.sh
```

Betik uygulamayı derler, `~/Applications/Nabız.app` olarak kurar ve başlatır. İlk açılışta oturum açılışında otomatik başlama etkinleştirilir (⚙ menüsünden kapatılabilir).

## Nasıl çalışır?

| Veri | Kaynak |
|---|---|
| İşlemci | `host_processor_info` tick farkları |
| Bellek | `host_statistics64` (Etkinlik Monitörü ile aynı hesap), `kern.memorystatus_vm_pressure_level` |
| Swap | `vm.swapusage` |
| İşlemler | `proc_pid_rusage` (kendi işlemlerin için hassas zaman + footprint), sistem işlemleri için `/bin/ps` |
| Ağ | `getifaddrs` (en* arayüzleri) |
| Pil | IOKit Power Sources |
| Sıcaklık | `ProcessInfo.thermalState` |

Hiçbir veri cihazdan çıkmaz; ağ bağlantısı yapmaz.

## Geliştirme

```sh
swift build                 # derle
./scripts/build.sh          # paketle, kur, başlat
"build/Nabız.app/Contents/MacOS/Nabiz" --snapshot docs/panel   # README görüntülerini yeniden üret
```

Kaynak kod `Sources/Nabiz/` altında:

- `Sampler.swift`: düşük seviye sistem ölçümleri
- `Monitor.swift`: durum, geçmiş, bildirimler, eylemler
- `Views.swift`: arayüz
- `App.swift`: menü çubuğu ve pencere
