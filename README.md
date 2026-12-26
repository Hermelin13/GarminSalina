# SalinaLive

**Živé odjezdy z Brna a IDS JMK přímo na hodinkách Garmin.**

SalinaLive je nezávislá aplikace pro Garmin Connect IQ, která zobrazuje nadcházející odjezdy tramvají, autobusů, trolejbusů a vlaků. Umožňuje rychle zjistit, kdy spoj odjíždí, kam jede a ze kterého stanoviště, bez nutnosti vytahovat telefon.

Aktuální vývojová verze: **0.5.1**  
API: [salinalive.adjcode.dev](https://salinalive.adjcode.dev/health)

> Aplikace je ve fázi vývoje a testování. Dostupnost v Connect IQ Store a webová verze jsou plánované, nikoli již vydané funkce.

## Funkce

- Vyhledávání zastávek podle názvu.
- Vyhledávání nejbližších zastávek pomocí GPS.
- Zobrazení odjezdů podle aktuálních dat nebo jízdního řádu.
- Zobrazení cílové zastávky, čísla linky, zpoždění a stanoviště, pokud jsou dostupné.
- Ukládání oblíbených zastávek a spojů.
- Oblíbené spoje pro celou linku nebo pouze konkrétní směr.
- Filtrování tramvají, autobusů, trolejbusů a vlaků v libovolné kombinaci.
- Automatické obnovení dat na odjezdové tabuli přibližně každých 30 sekund.
- Pozvolné rolování dlouhých názvů po dvousekundové pauze.
- Přizpůsobení rozložení malým kulatým, větším AMOLED a hranatým displejům.
- Obnova uložené zastávky při změně jejího identifikátoru v datech dopravce.

## Jak číst odjezdy

| Označení | Význam |
| --- | --- |
| **Jízdní řád (JŘ)** | Plánovaný odjezd bez aktuálního odhadu. |
| **Odhad (ODH)** | Odhadovaný čas odjezdu z aktuálních dat. |
| **Živě (LIVE)** | Čas založený na živých datech. |
| **+2m** | Zpoždění přibližně dvě minuty. |
| **st. 6** | Stanoviště číslo 6. |
| **9'** | Odjezd přibližně za devět minut. |
| **Stará data** | Data již nemusí odpovídat aktuální situaci. |

Zelený čas odjezdu označuje živý nebo odhadovaný údaj, bílý čas označuje jízdní řád a šedý čas upozorňuje na zastaralá data. Zpoždění se zobrazuje jako doplňující informace; k již zobrazenému odhadu jej nepřičítejte znovu.

Údaje závisí na dostupnosti a kvalitě dat dopravce. Odhad odjezdu není zárukou přesného času příjezdu vozidla.

## Podporované profily zařízení

V dosavadních aktualizacích bylo do konfigurace aplikace přidáno **22 profilů Garmin Connect IQ**. Varianty sdílející profil mohou být v SDK seskupené pod jedním názvem.

| Řada | Modely |
| --- | --- |
| Forerunner | 165, 165 Music, 255, 255 Music, 255S, 255S Music, 265, 265S, 955 / Solar, 965 |
| fēnix | 7, 7 Pro, 7 Pro Solar (bez Wi-Fi), 7S, 7X, 8 Solar 47 mm |
| Venu | Sq 2, Sq 2 Music, 3, 3S |
| vívoactive | 5 |
| epix | Gen 2 |

Forerunner 955 byl vyzkoušen také na fyzických hodinkách. Část ostatních profilů byla testována v simulátoru; nové responzivní rozložení 0.5.1 ještě vyžaduje ověření finálního vykreslení a všech funkcí na jednotlivých modelech.

Přesný seznam aktivních cílů sestavení je v souboru `manifest.xml`.

## Ovládání

### Hodinky s tlačítky

| Ovládací prvek | Funkce |
| --- | --- |
| START / SELECT | Potvrzení volby nebo ruční obnovení odjezdů |
| UP / DOWN | Pohyb mezi položkami nebo stránkami odjezdů |
| MENU | Otevření nabídky aplikace |
| BACK | Návrat na předchozí obrazovku |

### Dotykové hodinky

Na podporovaných větších nebo hranatých dotykových displejích lze klepnutím na horní část obrazovky (MENU) otevřít nabídku. Klepnutí mimo tuto oblast odpovídá potvrzení aktuální volby nebo obnovení tabule. K pohybu lze využít také gesta podporovaná konkrétním zařízením.

## Architektura

```mermaid
flowchart LR
    Garmin["Garmin Connect IQ"] -->|"HTTPS"| Tunnel["Cloudflare Tunnel"]
    Tunnel --> API["Python API"]
    API --> DB["Lokální GTFS / SQLite"]
    API --> Data["Data IDS JMK / KORDIS JMK"]
```

Aplikace pro hodinky je napsána v jazyce **Monkey C**. Python server získává a zpracovává dopravní data, klientovi poskytuje kompaktní JSON odpovědi a používá lokální databázi jízdních řádů. Cloudflare Tunnel zpřístupňuje API prostřednictvím HTTPS bez nutnosti vystavovat místní port přímo do internetu.

Pro živé odjezdy musí být dostupný server, tunel a internetové připojení hodinek nebo spárovaného telefonu.

## Spuštění ve vývojovém prostředí

### Požadavky

- [Garmin Connect IQ SDK](https://developer.garmin.com/connect-iq/).
- Visual Studio Code s rozšířením Monkey C.
- Nainstalované profily hodinek v Connect IQ SDK Manageru.
- Vlastní vývojářský klíč Garmin.
- Python 3 a internetové připojení pro server.

### 1. Spuštění serveru

Z kořenové složky repozitáře ve Windows:

```powershell
cd server
py server.py
```

Na macOS nebo Linuxu lze místo `py` použít `python3`.

Při prvním spuštění si server připraví místní data jízdních řádů. Terminál se serverem musí zůstat spuštěný. Funkčnost lze ověřit na:

```text
http://127.0.0.1:8080/health
```

Pokud se na Windows objeví chyba zamčené databáze, nejprve zkontrolujte, zda neběží druhá instance serveru. Databázi ani původní data bez zálohy nemažte.

### 2. Zpřístupnění API přes Cloudflare Tunnel

Pro současný vývoj je nastavena tato veřejná adresa:

```text
https://salinalive.adjcode.dev
```

V konfiguraci publikované aplikace tunelu je potřeba nasměrovat požadavky na místní HTTP server:

| Nastavení | Hodnota |
| --- | --- |
| Hostname | `salinalive.adjcode.dev` |
| Service URL | `http://127.0.0.1:8080` |

Veřejná adresa používá HTTPS, zatímco spojení tunelu s místním Python serverem používá HTTP.

Po spuštění serveru i tunelu ověřte dostupnost:

```powershell
curl.exe -i https://salinalive.adjcode.dev/health
```

Pokud server běží na domácím počítači, vypnutí počítače nebo zastavení serveru způsobí nedostupnost živých dat.

### 3. Sestavení aplikace pro Garmin

1. Otevřete složku projektu obsahující `manifest.xml` a `monkey.jungle` ve VS Code.
2. Vyberte nainstalovaný Connect IQ SDK a nastavte vlastní vývojářský klíč.
3. Pro kontrolu v simulátoru stiskněte **Ctrl + F5**.
4. Vyberte cílový model hodinek.
5. Otestujte načtení dat, výběr zastávky, oblíbené, filtry, rolování a ovládání.

Při sestavení pro fyzické hodinky je nutné vytvořit soubor `.prg` pro konkrétní model a zkopírovat jej do složky `GARMIN/APPS` zařízení. Po změně zdrojového kódu je potřeba sestavit nový soubor.

## API

| Endpoint | Účel |
| --- | --- |
| `GET /health` | Kontrola dostupnosti serveru |
| `GET /search?q=...` | Vyhledání zastávek podle názvu |
| `GET /nearby?lat=...&lon=...` | Vyhledání zastávek podle polohy |
| `GET /departures?stop_id=...&mode_mask=15` | Nadcházející odjezdy ze zastávky |
| `GET /lines?stop_id=...` | Dostupné linky a směry na zastávce |

Parametr `mode_mask` je bitová maska druhů dopravy: tramvaj = 1, vlak = 2, autobus = 4, trolejbus = 8. Hodnota 15 zahrnuje všechny čtyři druhy dopravy.

Při změně identifikátorů zastávek aplikace používá přesné vyhledávání názvu (`exact=1`) a novou zastávku uloží až po ověření platnosti. Nejednoznačné náhrady musí uživatel potvrdit.

## Struktura projektu

```text
GarminSalina/
├── manifest.xml         # Aplikace, oprávnění a cílové modely
├── monkey.jungle        # Konfigurace sestavení
├── source/              # Zdrojový kód Monkey C
│   └── SalinaView.mc
├── resources/           # Grafické a textové zdroje, nastavení
│   ├── drawables/       # Logo a ikony
│   └── fonts/           # Kompaktní bitmapové fonty
├── server/
│   ├── server.py        # Python API
│   └── data/            # Lokální data (nevkládají se do Gitu)
├── .gitignore
└── README.md
```

Vývojářský klíč, přístupové údaje Cloudflare, lokální databáze a vygenerované soubory `.prg` nebo `.iq` nepatří do veřejného repozitáře.

## Plán dalšího vývoje

- [x] Odjezdy v reálném čase a podle jízdního řádu.
- [x] Oblíbené zastávky a oblíbené spoje.
- [x] Filtry podle druhu dopravy.
- [x] GPS vyhledávání zastávek.
- [x] Logo SalinaLive.
- [x] Responzivní rozložení pro hranaté a velké kulaté displeje.
- [ ] Dokončení testování všech současných profilů.
- [ ] Rozšíření podpory o další modely Garmin.
- [ ] Stabilní dlouhodobý provoz API.
- [ ] Vydání v Garmin Connect IQ Store.
- [ ] Propagační web a webová verze SalinaLive s GPS, filtry a oblíbenými.

## Zdroje dat a poděkování

- [KORDIS JMK / IDS JMK](https://www.idsjmk.cz/) – dopravní data a jízdní řády v Jihomoravském kraji.
- [data.brno.cz](https://data.brno.cz/) – otevřená data města Brna.
- [Garmin Connect IQ](https://developer.garmin.com/connect-iq/) – vývojářská platforma.
- **DejaVu Sans Condensed** – zdroj kompaktních bitmapových písem; licence je přiložena v souboru `LICENCE-FONT-DejaVu.txt`.

SalinaLive je nezávislý projekt. Není oficiální aplikací společnosti Garmin, KORDIS JMK ani dopravních podniků. Dostupnost dat a přesnost odjezdů závisí na zdrojových službách.

---

**SalinaLive – Brno a IDS JMK na zápěstí.**
