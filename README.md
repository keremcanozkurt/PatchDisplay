# PatchDisplay

Bir sanal ekran oluşturup onu başka bir ekranın seçilen bir alanında gösteren macOS menü çubuğu uygulaması.

1. `CGVirtualDisplay` ile seçilen alan boyutunda bir sanal ekran oluşturur.
2. ScreenCaptureKit ile sanal ekranı yakalar. İlk kare geldiğinde sanal ekranı ana ekran yapar (menü çubuğu ve Dock oraya geçer) ve görüntüyü hedef ekranda seçilen alana çizer; hedef ekranın geri kalanı siyah kalır.
3. İmlecin hedef ekrana geçmesini engeller.

Uygulama durunca sanal ekran kaldırılır ve macOS önceki ekran düzenine döner.

## Gereksinimler

- Apple Silicon Mac, macOS 13 veya üstü
- Derlemek için Xcode Command Line Tools (`xcode-select --install`)

## Derleme ve kurulum

```bash
./build.sh
cp -R build/PatchDisplay.app /Applications/
open /Applications/PatchDisplay.app
```

İlk açılışta **Sistem Ayarları → Gizlilik ve Güvenlik → Ekran Kaydı** altında PatchDisplay'i açın ve uygulamayı yeniden açın (izin uyarısındaki "Yeniden aç" düğmesi bunu yapar). İzin verilmeden uygulama ekran düzenine dokunmaz.

Hazır `.app` başka bir Mac'e kopyalanırsa karantina etiketi kaldırılmalı:

```bash
xattr -dr com.apple.quarantine /Applications/PatchDisplay.app
```

## Alan seçimi

Uygulama hiçbir ekran boyutu varsaymaz. İlk açılışta hedef ekranda (varsayılan: dahili ekran) bir alan seçici açılır:

- Mavi kutuyu görüntünün çıkacağı alana yerleştir.
- Sürükle: taşı · kenar/köşe: boyutlandır · oklar: 1 pt kaydır · Shift+ok: 1 pt boyutlandır
- **Enter** kaydeder ve başlatır, **Esc** iptal eder.

Sonradan değiştirmek için menüden **Alanı ayarla…**. Başka bir ekranı hedeflemek için **Hedef ekran** altından seçin; seçici o ekranda açılır.

## Kısayollar ve güvenli mod

- **⌃⌥⌘P**: her yerden başlatır veya durdurur. Ekranda bir şey görünmese de çalışır.
- Uygulamayı **Shift** basılıyken açmak güvenli moddur: otomatik başlatma yapılmaz.

## Ayar dosyası

Alan seçici `~/Library/Application Support/PatchDisplay/config.json` dosyasına yazar. Elle düzenlemek için menüden "Ayar dosyasını aç", ardından "Yeniden başlat".

| Alan | Anlamı |
|---|---|
| `x`, `y` | Görüntünün hedef ekranda başladığı nokta (point, sol üstten) |
| `width`, `height` | Görüntü alanının boyutu; sanal ekran da bu boyutta olur (point) |
| `refreshRate` | Sanal ekranın ve yakalamanın yenileme hızı, varsayılan 60 |
| `hiDPI` | Retina (2x) sanal ekran, varsayılan `true` |
| `lockCursor` | İmleci hedef ekrandan uzak tut, varsayılan `true` |
| `targetDisplayID` | Görüntünün çizileceği ekran; yoksa dahili ekran |

Menüdeki "Girişte başlat" uygulamayı oturum açılışına ekler.

## Davranış

- Yakalama durursa (örneğin uykudan sonra) sanal ekran korunur, sadece yakalama yeniden başlatılır. Üst üste 4 başarısızlıkta uygulama durur ve normal ekran düzeni geri gelir.
- Ekran düzeni değişirse sanal ekran yeniden ana ekran yapılır. Hedef ekran ayrılırsa uygulama durur.
- `CGVirtualDisplay` Apple'ın belgelenmemiş bir API'sidir. Uygulama başlamadan önce gereken sınıfların ve metotların bulunduğunu kontrol eder; yoksa başlamaz.
- macOS 15 ve sonrası, ekran kaydı yapan uygulamalar için izni periyodik olarak yeniden sorar.
