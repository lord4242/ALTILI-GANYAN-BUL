# Üretim güvenliği ve işletim notları

## Korunan temel sürüm

- Geri dönüş dalı: `archive/stable-2026-12-11`
- Bu geliştirme dalı: `hardening/scale-and-data-integrity`
- Temel sürüm commit'i: `2fc191c`
- Temel sürümde doğrulananlar: ikinci altılı pozitif testi (Fairview), tek altılı programda sahte ikinci altılıyı reddetme, tüm koşu analizi, kupon uçtan uca testi ve Worker/APK derlemesi.
- Temel APK SHA-256: `7b77ce766a19e020c92101fe6dc88c3f94ccf4ce7a57543249ab57a99625faa7`

## Bu dalda yapılan korumalar

- TJK günlük hipodrom listesi ve hipodrom koşu kartı için Worker isolate'ı içinde 20 saniyelik kısa ömürlü sıcak önbellek eklendi.
- Aynı isolate içinde aynı URL/tarih için eşzamanlı gelen istekler tek TJK indirme/ayrıştırma işlemini paylaşır.
- Önbelleğe alınan nesneler kopyalanır; Gemini altılı işaretlerini işlerken paylaşılan ham veriyi değiştiremez.
- Önbellek anahtarları tam TJK URL'sini ve PDF adresini içerir; tarih/hipodrom farklıysa veri karışmaz.
- Kupon isteğinde altılı numarası yalnızca 1 veya 2 olabilir; bütçe 1-100000 aralığında, hipodrom kimliği sınırlı uzunlukta doğrulanır.
- Önceki kupon girdisi yalnızca altı ayak ve 1-99 arası geçerli at numaraları içeriyorsa varyasyon mantığına alınır.
- `.github/workflows/validate.yml` üretim dışı dallarda ve main'e PR açıldığında Wrangler dry-run derlemesi ve kritik veri koruma kontrolleri çalıştırır.

## Önemli sınırlar

Bu sıcak önbellek kalıcı değildir; Cloudflare Worker isolate'ları arasında paylaşılmaz ve yeniden dağıtımda sıfırlanır. Dolayısıyla dağıtık hız sınırlaması, kalıcı önbellek veya gerçek çok kullanıcılı kapasite garantisi değildir. Bunun için Cloudflare KV/Cache API veya Durable Objects ile tasarlanmış paylaşımlı cache/rate-limit gerekir. Şu anda wrangler yapılandırmasında bu servis binding'leri tanımlı değildir; secret veya hesap yapılandırması varsayılmamıştır.

## Yayın kapıları

1. Önce `Validate Worker` workflow'u başarılı olmalı.
2. Güncel TJK tarihi Europe/Istanbul üzerinden belirlenmeli; API cevabındaki tarih istenen tarihle aynı olmalı.
3. Her koşunun at listesi boş olmamalı. Eksik HTML/PDF sessizce başarılı programa dönüştürülmemeli.
4. Altılı havuzu resmî işaretle kanıtlanmalı; koşu sayısı ikinci altılı kanıtı değildir.
5. Altı ardışık koşu ve altı koşunun her birinde at listesi doğrulanmalı.
6. İkinci altılı pozitif testi ve tek altılı programda ikinci altılı negatif testi çalışmalı.
7. Gemini seçimi yalnızca ilgili koşuda gerçekten listelenmiş at numaralarından oluşmalı.
8. Üretim Worker smoke testleri ve APK derlemesi başarılı olmadan main'e alınmamalı.

## Ölçeklenme öncesi zorunlu işler

- KV/Cache API veya Durable Objects tabanlı dağıtık cache ve rate limit.
- 1/10/25/50 eşzamanlı kullanıcı yük testi; p95 gecikme, 5xx oranı ve Gemini/TJK kota tüketimi ölçümü.
- İstek başına Gemini harcama/çağrı bütçesi, kontrollü concurrency ve 429 için geri çekilme.
- Programın kaynak zamanı/hash'i, önbellek yaşı ve son güncellenme bilgisini istemciye açıkça bildirme.
- İzleme: TJK fetch süresi, Gemini başarı/kota oranı, cache hit oranı, p50/p95, 4xx/5xx.
- Ana dal koruması: PR zorunluluğu, başarılı Validate Worker kontrolü, doğrudan push kapalı ve force-push kapalı.

## Kullanıcının ekran kaydı (11 Aralık)

23,6 saniyelik kayıtta İzmir seçili iken ilk ekranda TJK koşu/at verisi yükleniyor durumu görülüyor; daha sonra 7 koşu listeleniyor ve Gemini analiz/kupon ekranları açılıyor. Kayıt, ilk veri yüklemesinin gecikebildiğini gösteriyor; ancak yükleme göstergesinin sonuç geldikten sonra kesin olarak takılı kaldığını tek başına kanıtlamıyor. Android tarafında program, analiz ve kupon yükleme durumları ayrı izlenmeli ve her başarı/hata/iptal yolunda ilgili loading durumu kapatılmalı.

## Geri dönüş

Sorunlu sürüm main'e alınırsa, `archive/stable-2026-12-11` temel kod geri dönüş noktasıdır. APK'nın kendisi Git dalında değildir; CI artifact veya ayrı sürüm deposunda saklanmalıdır. Temel APK'nın SHA-256 değeri yukarıdadır.
