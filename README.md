# termux-glibc

[![test](https://github.com/ssfuisu/termux-glibc/actions/workflows/test.yml/badge.svg?branch=main)](https://github.com/ssfuisu/termux-glibc/actions/workflows/test.yml)

Termux'ta tek komutla **glibc modu**. Android'de normalde açılmayan Linux programları
ve scriptleri root olmadan çalışır.

```
~ $ tg
~ tg ./linux-programi      # sıradan Linux (glibc) programı
~ tg ./alpine-programi     # Alpine (musl) programı
~ tg ./pc-programi         # x86_64 / x86 programı (box64 ile)
~ tg ./script.sh           # #!/bin/bash, #!/usr/bin/env ... scriptleri
~ tg exit
~ $
```

## Kurulum

```bash
curl -fsSL https://raw.githubusercontent.com/ssfuisu/termux-glibc/main/install.sh | bash
```

Sonra `tg` yaz. Eksik paketleri kurucu kendisi kurar.

| Gerekli | |
| --- | --- |
| Termux | **F-Droid veya GitHub** sürümü. Google Play sürümü glibc çalıştıramaz. |
| Mimari | `aarch64` (hemen hemen tüm yeni telefonlar) veya `x86_64` |
| İndirme | yaklaşık 110 MB |
| Disk | yaklaşık 550 MB |

## Kullanım

| Komut | Ne yapar |
| --- | --- |
| `tg` | glibc moduna girer, `exit` ile çıkılır |
| `tg KOMUT ...` | tek bir komutu glibc modunda çalıştırır |
| `tg -c 'KOMUTLAR'` | bir kabuk satırını glibc modunda çalıştırır |
| `tg -s zsh` | glibc moduna zsh (veya `fish`) ile girer |
| `tg -p KOMUT ...` | proot ile çalıştırır: daha yavaş, daha uyumlu |
| `tg -n KOMUT ...` | glibc modundayken normal Termux ortamında çalıştırır |
| `tg get SAHİP/PROJE` | GitHub'dan Linux programı indirip kurar |
| `tg --why PROGRAM` | bir programın neden çalışmadığını açıklar |
| `tg --musl-lib AD` | Alpine programları için kütüphane ekler |
| `tg --doctor` | kurulumu kontrol eder |
| `tg --update` | son sürüme günceller |
| `tg --uninstall` | tg'yi kaldırır, paketlere dokunmaz |

### Program indirmek: `tg get`

```bash
tg get sahip/proje            # son sürüm
tg get sahip/proje@v1.2.0     # belirli sürüm
tg get https://site/arac-linux-arm64.tar.gz
tg get                        # kurulanları listele
tg get -r proje               # sil
```

Yayınlar içinden cihazına uygun Linux dosyasını seçer, GitHub'ın verdiği SHA-256 ile
doğrular ve programı glibc modunda PATH'e ekler. arm64 sürümü yoksa x86_64 sürümünü
kurar. İndirilen programı `tg` denetlemez; yalnızca güvendiğin projeleri kur.

### Bir program çalışmazsa

`tg` sebebini söylemeye çalışır:

```
~ tg ./program
tg: libX11.so.6 eksik (libx11-glibc)
tg: Kurmak için: pkg install libx11-glibc
```

Aynı bilgiyi istediğin zaman `tg --why ./program` ile alırsın. Statik programlarda
(çoğu Go programı) DNS sorunu olursa `tg -p ./program` dene.

### Paket kurmak

glibc modunda `pkg install X`, varsa `X-glibc` paketini kurar. Termux sürümünü
istersen: `tg -n pkg install X`.

### Ayarlar

| | |
| --- | --- |
| bash | `~/.tgrc` (`~/.bashrc` okunmaz) |
| zsh, fish | kendi `~/.zshrc` ve `config.fish` dosyaların okunur, sonra tg prompt'u eklenir |
| `TG_SHELL=zsh` | `tg` hep bu kabukla açılır; `~/.bashrc` içine `export TG_SHELL=zsh` yaz |

tmux'u glibc modunda kullanmak için önce `tg`, sonra `tmux` aç. Önceden açık bir tmux
sunucusu varsa yeni pencereler onun ortamını alır.

## Nasıl çalışır

`grun` tek bir programı açar ama o programın başlattığı diğer programlara karışamaz.
`tg` ise küçük bir kütüphaneyi ([`src/tgexec.c`](src/tgexec.c)) süreçlere yükler. Bir
program başlatılırken:

1. Programın türüne bakılır: glibc programı Termux'un glibc yükleyicisiyle, musl
   programı bu depodaki musl yükleyicisiyle, x86 programı box64 ile açılır.
2. `/bin`, `/usr/bin` gibi yollar önce `$PREFIX/glibc/bin`, sonra `$PREFIX/bin` içinde
   aranır. Script başındaki `#!` satırları da buna dahildir.
3. Program kendi yolunu (`/proc/self/exe`) sorduğunda doğru cevabı alır. Node ve Bun
   gibi programlar buna ihtiyaç duyar.

Programlar değiştirilmez, `patchelf` gerekmez.

## Sınırlar

- glibc sürümü olmayan Termux paketleri (ör. `vim`) glibc modunda da çalışır, ama
  Android'in kendi kütüphanesiyle (bionic). glibc'ye çevirmek için yeniden derlemek
  gerekir.
- Statik programların başlattığı programlara `tg` karışamaz; `tg -p` bunu çözer.
- x86 programları box64 ile çevrilerek çalışır, yani daha yavaştır; hepsi çalışmaz.
- `/sdcard` içinden program çalışmaz (Android izin vermez); `~` altına kopyala.

## Geliştirme

```bash
src/build.sh              # exec katmanını derler (--musl: musl yükleyicisini de)
tests/run.sh x86_64       # resmi Termux docker imajında uçtan uca test
tests/run.sh aarch64      # x86_64 makinede qemu-user binfmt gerekir
```

Her değişiklik GitHub Actions'ta iki mimaride de test edilir. Yeni sürüm için
`TG_VERSION` değerini hem `install.sh` hem `bin/tg` içinde artırıp `main`'e gönder;
`tg --update` yeni sürümü bu numaradan anlar. Belirli bir dalı, etiketi veya commit'i
kurmak için: `curl ... | TG_REF=ad bash`.

## Lisans

[MIT](LICENSE). `lib/` içindeki musl yükleyicisi [kendi MIT lisansıyla](lib/COPYRIGHT.musl)
dağıtılır; değişiklikleri [`src/build-musl.sh`](src/build-musl.sh) içindedir.
