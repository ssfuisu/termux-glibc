# termux-glibc

Termux'ta tek komutla **glibc modu**. Android'de normalde açılmayan sıradan Linux
programları ve scriptleri, root ve proot olmadan doğrudan çalışır.

```
~ $ tg
~ tg ./linux-programi      # /lib/ld-linux-aarch64.so.1 isteyen programlar
~ tg ./script.sh           # #!/bin/bash, #!/usr/bin/env ... scriptleri
~ tg exit
~ $
```

## Kurulum

```bash
curl -fsSL https://raw.githubusercontent.com/ssfuisu/termux-glibc/main/install.sh | bash
```

Eksik paketleri (`glibc-repo`, `glibc-runner`, `coreutils-glibc`, `libstdc++` vb.)
kendisi kurar. İndirme yaklaşık 90 MB, kurulu hali yaklaşık 430 MB.

- Termux **F-Droid veya GitHub** sürümü olmalı. Google Play sürümü glibc çalıştıramaz.
- Mimari `aarch64` veya `x86_64` olmalı.

## Kullanım

| Komut | Ne yapar |
| --- | --- |
| `tg` | glibc moduna girer, `exit` ile çıkılır |
| `tg KOMUT ...` | tek bir komutu glibc modunda çalıştırır |
| `tg -c 'KOMUTLAR'` | bir kabuk satırını glibc modunda çalıştırır |
| `tg -n KOMUT ...` | glibc modundayken bir komutu normal Termux ortamında çalıştırır |
| `tg --doctor` | kurulumu kontrol eder |
| `tg --update` | son sürüme günceller |
| `tg --uninstall` | tg'yi kaldırır, paketlere dokunmaz |

glibc modunda `pkg install X`, varsa `X-glibc` paketini kurar. Termux sürümünü
istersen: `tg -n pkg install X`.

Kendi alias ve ayarların için `~/.tgrc` dosyasını kullan (`~/.bashrc` okunmaz).

## Nasıl çalışır

`grun` tek bir programı açar ama o programın başlattığı diğer programlara karışamaz.
`tg` ise küçük bir kütüphaneyi (`src/tgexec.c`) tüm süreçlere yükler. Bir program
başlatılırken:

1. Sıradan Linux programıysa Termux'un glibc yükleyicisiyle açılır.
2. `/bin`, `/usr/bin` gibi yollar önce `$PREFIX/glibc/bin`, sonra `$PREFIX/bin` içinde
   aranır. Script başındaki `#!` satırları da buna dahildir.
3. Program kendi yolunu (`/proc/self/exe`) sorduğunda doğru cevabı alır. Node ve Bun
   gibi programlar buna ihtiyaç duyar.

Programlar değiştirilmez, `patchelf` gerekmez.

## Sınırlar

- glibc sürümü olmayan Termux paketleri (ör. `vim`) glibc modunda da çalışır, ama
  Android'in kendi kütüphanesiyle (bionic). Bir programı glibc'ye çevirmek için
  yeniden derlemek gerekir.
- **musl** için derlenmiş (Alpine) dinamik programlar çalışmaz.
- Başka mimarinin programları (ör. telefonda x86_64) çalışmaz; `box64-glibc` gerekir.
- Statik programlar açılır, ama kendi başlattıkları programlara `tg` karışamaz. Statik
  Go programları `/etc/resolv.conf` bulamadığı için DNS sorunu yaşayabilir.
- `/sdcard` içinden program çalışmaz (Android izin vermez); `~` altına kopyala.

## Geliştirme

```bash
src/build.sh              # lib/ içindeki kütüphaneleri yeniden derler
tests/run.sh x86_64       # resmi Termux docker imajında uçtan uca test
tests/run.sh aarch64      # x86_64 makinede qemu-user binfmt gerekir
```
