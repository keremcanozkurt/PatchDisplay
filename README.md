# PatchDisplay

Kırık bir MacBook ekranının sağlam kısmını kullanmak için menü çubuğu uygulaması. BetterDisplay'in "virtual screen + stream" özelliğini aynı mekanizmayla yapar:

1. `CGVirtualDisplay` (CoreGraphics'in özel API'si) ile istenen boyutta bir sanal ekran oluşturur ve onu ana ekran yapar (menü çubuğu, Dock oraya geçer).
2. ScreenCaptureKit ile sanal ekranı yakalar, dahili ekranı kaplayan siyah bir pencerede ayarlanan bölgeye çizer.
3. İmlecin dahili ekrana (kırık alana) geçmesini engeller.

Uygulama kapanınca sanal ekran kaybolur, macOS eski düzene döner.

## Gereksinimler

- Apple Silicon Mac, macOS 13 veya üstü
- Derlemek için Xcode Command Line Tools (`xcode-select --install`)

## Derleme ve kurulum

```bash
./build.sh
cp -R build/PatchDisplay.app /Applications/
open /Applications/PatchDisplay.app
```

İlk açılışta **Sistem Ayarları → Gizlilik ve Güvenlik → Ekran Kaydı** altında PatchDisplay'i aç. Uygulama izin gelene kadar 3 saniyede bir stream'i yeniden dener; macOS yine de yeniden başlatmayı isterse uygulamayı kapatıp aç. İmza sabit bir gereksinimle atıldığı için izin yeniden derlemelerde korunur.

Hazır `.app` başka bir Mac'e kopyalanırsa karantina etiketi kaldırılmalı:

```bash
xattr -dr com.apple.quarantine /Applications/PatchDisplay.app
```

## Ekranına göre ayarlama

Uygulama hiçbir ekran boyutunu varsaymaz. İlk açılışta hedef ekranda (varsayılan: dahili ekran) bir alan seçici açılır:

- Mavi kutuyu ekranın **sağlam** kısmına oturt. Kutudaki ızgara, kırık şeritleri görmeyi kolaylaştırır.
- Sürükle: taşı · kenar/köşe: boyutlandır · oklar: 1 pt kaydır · Shift+ok: 1 pt boyutlandır
- **Enter** kaydeder ve stream'i başlatır, **Esc** iptal eder.

Sonradan değiştirmek için menüden **Alanı ayarla…**. Başka bir ekranı hedeflemek için **Hedef ekran** altından seç; seçici o ekranda açılır.

## Ayar dosyası

Seçici `~/Library/Application Support/PatchDisplay/config.json` dosyasına yazar. Elle düzenlemek istersen menüden "Ayar dosyasını aç", sonra "Yeniden başlat".

| Alan | Anlamı |
|---|---|
| `x`, `y` | Görüntünün hedef ekranda başladığı nokta (point, sol üstten) |
| `width`, `height` | Görüntü alanının boyutu; sanal ekran da bu boyutta olur (point) |
| `refreshRate` | Sanal ekranın ve stream'in yenileme hızı, varsayılan 60 |
| `hiDPI` | Retina (2x) sanal ekran, varsayılan `true` |
| `lockCursor` | İmleci kırık ekrandan uzak tut, varsayılan `true` |
| `targetDisplayID` | Görüntünün çizileceği ekran; yoksa dahili ekran |

Menüdeki "Girişte başlat" uygulamayı oturum açılışına ekler.
