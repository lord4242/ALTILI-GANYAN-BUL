# Operasyon ve Koruma Notları

## Korunan temel sürüm

- Arşiv dalı: `archive/stable-2026-12-11`
- Ana dalın arşiv alındığı tarih: 2026-12-11
- Kaynak: `main` dalındaki doğrulanmış sürüm
- Son doğrulanan Worker dağıtımı: commit `2fc191c` (GitHub Actions run `48751515549`)
- APK: `app-release.apk`, 49 MB
- APK SHA-256: `7b77ce766a19e020c92101fe6dc88c3f94ccf4ce7a57543249ab57a99625faa7`

Bu dal, çalışan sürüme geri dönüş noktasıdır. Yeni geliştirmeleri doğrudan bu arşiv dalına yapmayın.

## Doğrulanmış davranışlar

- Gerçek ikinci altılı bulunan yabancı programda ikinci altılı kuponu üretildi.
- Tek altılı bulunan programda ikinci altılı uydurulması reddedildi; beklenen hata `503 NO_VALID_SIXLI_PROGRAM`.
- Tüm koşu analizi ve kupon uçtan uca testleri başarılı oldu.
- Worker dağıtımı ve Android APK derlemesi başarılı oldu.

## Veri doğruluğu için yayın kapıları

Her sürümde aşağıdakiler geçmeden üretime çıkmayın:

1. Tarih Europe/Istanbul saat diliminde belirlenmeli; istenen yarış tarihi yanıtta aynen dönmeli.
2. Hipodrom, o tarihin resmî TJK programında bulunmalı.
3. Koşular ve her koşunun at listesi boş olmamalı; eksik/bozuk PDF veya HTML sessizce başarılı yanıta çevrilmemeli.
4. Altılı başlangıçları resmî program kanıtıyla doğrulanmalı. Koşu sayısı tek başına ikinci altılı kanıtı değildir.
5. Altı ardışık koşunun tamamında at listesi bulunmalı.
6. İkinci altılı için gerçek pozitif test ve tek-altılı programda negatif test çalışmalı.
7. Gemini yanıtı, geçerli at numaralarına ve doğru koşu numaralarına bağlanmalı; eksik yanıtlar sessizce güvenilir AI analizi gibi gösterilmemeli.
8. Üretim smoke testleri geçmeden APK/Worker sürümünü yayınlamayın.

## Ölçek büyümesi: takip edilmesi gereken riskler

- Worker ve TJK/Gemini dış servisleri için eşzamanlı istek ve hız sınırları.
- Her istek içinde TJK sayfası/PDF ve Gemini çağrılarının tekrarlanması; trafik artınca gecikme ve kota tüketimi.
- Zaman aşımı, yeniden deneme ve eşzamanlı isteklerin dış servisleri daha da yüklemesi.
- Tarih/hipodrom bazlı doğrulanmış program önbelleği ihtiyacı. Önbellek anahtarı en azından tarih + hipodrom + kaynak sürümünü içermeli; program güncellenince eski veri geçersizleşmeli.
- İstek gövdelerinde bütçe, tarih, hipodrom ve önceki kupon alanlarının sıkı doğrulanması.
- Loglarda API anahtarı veya kullanıcıya ait hassas verinin tutulmaması.
- Üretim gözlemi: 4xx/5xx oranı, TJK fetch süresi, Gemini hata/kota oranı, p50/p95 gecikme, önbellek isabeti ve istek sayısı.

## Trafik artmadan önce yapılacak işler

- Worker için kontrollü concurrency/rate limit ve istemci tarafında geri çekilmeli retry.
- Tarih/hipodrom bazlı kısa TTL önbellek; güncel program değişikliği için kontrollü yenileme ve eski veri kullanıldığını belirten kaynak zamanı.
- Gemini çağrıları için istek başına bütçe, timeout, sınırlı retry ve gerektiğinde açık hata.
- Büyük analizleri parçalara ayırma; aynı programı isteyen eşzamanlı isteklerde tek fetch sonucunu paylaşma.
- Otomatik yük testi: 1, 10, 25, 50 eşzamanlı kullanıcı; p95 gecikme, hata oranı ve dış servis kota tüketimini ölçme.
- Gözlemlenebilirlik ve alarm eşikleri ekleme.
- Android istemcisinde yükleme, başarı ve hata durumlarını ayrı yönetme; eski/önbellek verisini yeni program gibi göstermeme.

## Ekran kaydı inceleme notu (11 Aralık)

Sağlanan 23,6 saniyelik ekran kaydında program ilk açılışta yükleniyor görünürken, daha sonra altılı ve kupon sonucu ekrana geliyor. Sonuçlar görünürken yükleme göstergesinin hâlâ dönüyor gibi kalması olası bir istemci durum senkronizasyonu problemidir. Android tarafında `loading` durumu başarı/hata yanıtında kesin kapatılmalı; ayrı ayrı program yükleme, analiz ve kupon durumları tutulmalıdır.

## Geri dönüş

Yeni sürüm sorun çıkarırsa bu arşiv dalındaki kaynak koduna dönün ve bu sürümle eşleşen APK'yı kullanın. Arşiv dalı APK ikilisini kendi başına içermez; APK'yı CI artifact deposunda veya ayrı, erişimi kısıtlı sürüm deposunda saklayın. APK bütünlüğünü yukarıdaki SHA-256 ile doğrulayın.
