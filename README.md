<p align="center"><img src="icon.png" width="128" alt=""></p>
<h1 align="center">Halny</h1>
<p align="center">Prawdziwa maszyna wirtualna Alpine Linux na iPhonie i iPadzie.</p>

*A real Alpine Linux VM for iOS 26: QEMU with JIT, SwiftUI with Liquid Glass, Live Activity and an on-device LLM reachable from the guest shell.*

- **Pełny system:** QEMU aarch64, UEFI, Limine, własne jądro Linux, btrfs z subwolumenami i `apk`.
- **JIT:** TCG tłumaczy kod gościa na kod ARM64 telefonu. JIT odblokowuje [StikDebug](https://github.com/StikDebug/StikDebug).
- **Terminal:** cztery konsole i konsola rozruchu z menu Limine, motywy, szklany pasek klawiszy.
- **AI na GPU:** model GGUF działa w aplikacji przez Metal, a w Alpine jest dostępny jako `ai "pytanie"` i API zgodne z OpenAI.
- **Live Activity:** obciążenie, pamięć i pauza na ekranie blokady oraz w Dynamic Island.
- **Zapis stanu:** po wyjściu z aplikacji RAM maszyny trafia na dysk, więc wracasz do tych samych procesów.

## Instalacja

1. Dodaj w SideStore źródło `https://github.com/deltaspacesystems-ksp/halny/releases/latest/download/source.json` albo pobierz `Halny.ipa` z [wydań](https://github.com/deltaspacesystems-ksp/halny/releases/latest).
2. Skonfiguruj StikDebug według jego instrukcji (plik parowania i VPN).
3. Otwórz Halnego i stuknij **Włącz przez StikDebug**. Trzeba to robić po każdym pełnym uruchomieniu aplikacji.

Wymagany jest iOS 26 lub nowszy. Aplikacji nie da się wydać w App Store, bo Apple nie pozwala tam na JIT.

## Ograniczenia

- Automatyczne testy obejmują symulator iOS. JIT przez StikDebug i model na GPU nie były jeszcze sprawdzone na prawdziwym urządzeniu.
- GPU nie jest widoczne wewnątrz maszyny. Obliczenia modelu wykonuje aplikacja, a nie Alpine.
- iOS blokuje GPU w tle, więc `ai` działa tylko, gdy Halny jest na ekranie.
- Bez opcji „Działaj w tle” iOS usypia maszynę po wyjściu z aplikacji.

## Dysk maszyny

| Partycja | System plików | Zawartość |
|---|---|---|
| `vda1` | FAT32, 512 MB | `/boot`: Limine, `limine.conf`, jądro, initramfs |
| `vda2` | btrfs (zstd) | `@` → `/`, `@home`, `@snapshots`, `@var_log` |

Konto `root` nie ma hasła i loguje się samo na konsolach aplikacji. Zanim wystawisz SSH, ustaw hasło lub klucz.

## Budowanie

Wszystko buduje GitHub Actions:

- `image.yml` tworzy dysk z `image/` i sprawdza go w QEMU: rozruch, sieć, `apk`, zapis i wznowienie stanu.
- `deps.yml` pobiera biblioteki QEMU z CI projektu UTM.
- `build.yml` buduje IPA, uruchamia maszynę w symulatorze iOS i publikuje wydanie.

Lokalnie na Macu: `brew install xcodegen`, `scripts/fetch_deps.sh iphoneos`, rozpakuj `vm.tar.gz` z wydania `image` do `App/Resources/vm`, potem `xcodegen generate`.

## Licencje

Kod Halnego jest na licencji GPL-2.0. Aplikacja zawiera QEMU 10.0.12 z łatkami [UTM](https://github.com/utmapp/UTM) (GPL-2.0), [llama.cpp](https://github.com/ggml-org/llama.cpp) (MIT) i [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) (MIT). Źródła QEMU i łatki są w wydaniu [`deps-1`](https://github.com/deltaspacesystems-ksp/halny/releases/tag/deps-1). Halny nie jest powiązany z projektami Alpine Linux ani UTM.
