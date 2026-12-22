# Šalina Brno — 0.1 (vývojová verze)

Nativní aplikace Connect IQ (Monkey C) navržená pro Garmin Forerunner 955 / Solar (260 × 260, MIP). Žádná data PID. Aplikace využívá pouze IDS JMK: tramvaje, trolejbusy, autobusy i regionální dopravu, včetně nočních spojů. V projektu jsou zdroje hodinek a samostatná datová služba. Nejde zatím o nainstalovaný produkt ani o vydání v Connect IQ Store.

## Ovládání

- Otevři Šalina Brno ze seznamu aplikací, případně přidej její Glance mezi přehledy. Glance čte poslední uložený odjezd, po 120 s vyžaduje otevření aplikace.
- Při prvním otevření se hledá výchozí zastávka (Hlavní nádraží, lze změnit). Potvrď vybranou zastávku START.
- Podrž UP/MENU pro „Nejbližší GPS“ (hodinky musí získat polohu, nejlépe venku), „Oblíbené“, přidání/odebrání aktuální zastávky, výchozí zastávku a ruční obnovu.
- UP/DOWN: další položky (4 řádky na obrazovce). START: vybrat zastávku / obnovit. BACK: návrat nebo konec aplikace.
- Otevřený panel se pokouší obnovovat každých 30 s. Odpočet je přepočítávaný lokálně. Internet zajišťuje Garmin Connect na spárovaném telefonu; při chybě není nová odpověď vydávána za aktuální data.

### Jak číst časy

| Značka | Význam |
|---|---|
| `LIVE` | Přímá předpověď odjezdu z GTFS TripUpdate, pokud ji zdroj dodá. |
| `ODH` | Odhad podle čerstvé GPS polohy vozidla a jízdního řádu. Není předpovědí dopravce. |
| `JŘ` | Čas podle jízdního řádu; zpoždění neznámé (ne nutně nula). |
| `STARÉ` | Poslední data nebo zdrojový čas jsou starší než 120 sekund. Obnov ručně. |

Aktuální kontrolovaný feed KORDIS obsahoval polohy vozidel, nikoliv TripUpdates, proto je v této verzi běžné `JŘ` nebo `ODH`, nikoli automaticky `LIVE`. Odhad je založen na unikátním ID spoje, soupise zastávek, čase vozidla a přibližné poloze na segmentu; pokud je informace nejednoznačná, chybí nebo je stará, aplikace nepředstírá znalost skutečného odjezdu. Možné chyby při výlukách, objížďkách, jiném pořadí zastávek, změně grafikonu a na místech s podobnými trasami. Nenahrazuje oficiální tabule IDS JMK. Zrušení spojů zachycujeme jen pokud je poskytuje TripUpdate; upozornění na výluky jsou plánované, nikoli součást 0.1.

## 1. Spusť server

Server stahuje oficiální jízdní řád při první inicializaci a nejvýše jednou za den. Realtime feed je sdílený v paměti, požadavky na něj nejvýše jednou za 20 s. Nedávná GPS data jsou používána maximálně 90 s; header feedu maximálně 120 s. Automaticky se řeší provozní dny, výjimky a časy nad 24:00. Celá síť zůstává v indexu, žádný seznam linek není natvrdo. Odjezdy řadíme podle předpokládaného času.

### Lokální test (Linux / macOS; Python 3.11+)

```sh
cd server
python3 -m unittest -v
python3 server.py
```

Na Windows může být nutné nainstalovat `tzdata` (`py -m pip install tzdata`) kvůli časovému pásmu Europe/Prague. První import potřebuje internet a asi 100 MB disku. Po spuštění zkus v prohlížeči:

- `http://127.0.0.1:8080/health`
- `http://127.0.0.1:8080/search?q=hlavni+nádraží`
- `http://127.0.0.1:8080/nearby?lat=49.1901&lon=16.6125` (veřejný bod v centru Brna)
- `http://127.0.0.1:8080/departures?stop_id=U1146N176`

Lokální HTTP slouží pouze k testování na PC, nikoli pro Garmin v terénu.

### Trvalé HTTPS nasazení (VPS nebo NAS s Dockerem)

Backend musí být dostupný po internetu přes **HTTPS s platným certifikátem**. Garmin nepoužívá tento lokální soubor přímo. Pro vlastní server se stabilní veřejnou doménou je přibalen Dockerfile, Compose a Caddy; jiná hostingová služba může použít pouze server/Dockerfile za vlastní HTTPS proxy. Vytvoř `.env` s `SALINA_DOMAIN=tvuj.skutecny.domenovy.nazev`, nastav DNS na server, zpřístupni TCP 80/443 po ověření firewallu a spusť `docker compose up -d --build`. Budoucí veřejný backend musí mít limity požadavků a kontrolu provozu (např. na reverzní proxy), dokud je prototyp určen pro osobní užití. Nesdílej interní port 8080 přímo na internetu.

Ověř `https://TVŮJ-SERVER/health`. Na serveru se neukládají souřadnice ani oblíbené zastávky; aplikace posílá polohu jen při výběru GPS. Provozovatel reverse proxy může mít vlastní přístupové logy. Pro zveřejnění ve Store zkontroluj licenční podmínky otevřených dat a zásady ochrany soukromí i Garmin Store policy. Žádné přihlašovací údaje nejsou potřeba k datům KORDIS.

## 2. Sestav pro Forerunner 955

1. Nainstaluj [Garmin Connect IQ SDK Manager](https://developer.garmin.com/connect-iq/sdk/), nejnovější SDK a konkrétní device profile `fr955`. Nastav v SDK Manageru aktivní SDK.
2. Do projektu v `garmin/` vlož funkční URL z kroku 1: `python3 configure.py https://TVŮJ-SERVER --stop "Hlavní nádraží"` (nebo změň `apiUrl` v `resources/settings/settings.xml`).
3. Vygeneruj vlastní vývojářský klíč v rozšíření Monkey C ve VS Code (`Monkey C: Generate a Developer Key`), ulož ho mimo projekt a zálohuj. Otevři složku `garmin/` ve VS Code. Sestav pomocí `Monkey C: Build for Device`, vyber `fr955`. Použij simulátor a otestuj GPS i webové požadavky. Při distribuci nepřikládej soukromý klíč.
4. Případně příkazová řádka:

```sh
monkeyc -f monkey.jungle -d fr955 -o SalinaBrno.prg -y /cesta/k/developer_key.der -w
```

5. Připoj vlastní hodinky USB. Zkopíruj skutečně sestavený soubor `SalinaBrno.prg` do složky `GARMIN/APPS`, bezpečně odpoj, ověř aplikaci v hodinkách. V případě problémů použij simulátor a zkontroluj firmware Garmin. Na hodinkách přidej aplikaci/přehled podle dostupné nabídky. Pro vydání do Store je nutný export IQ balíčku a schválení Garminem.

## Stav ověření

- Aktuální oficiální feed GTFS byl stažen a zpracován (72 146 spojů, 10 872 záznamů zastávek a stanovišť).
- Linka 36 i všechny noční linky N89–N99 jsou v datech. Lokální HTTP test vypsal skutečné odjezdy z Hlavního nádraží, včetně N89, N92 a N95. Realtime header v okamžiku testu byl 6 s starý; u tehdejších zobrazených spojů nebyl spolehlivý realtime odhad, a proto měly všechny značku JŘ. Po opravě formátu ID zastávek (např. U01357Z04 v realtime proti U1357Z4 v GTFS) další čerstvý test získal 18 využitelných GPS odhadů, včetně nočních linek N91, N97, N98 na Hybešově. Všechny značeny ODH, nikoliv LIVE.
- Devět automatických testů serveru prošlo včetně nočních spojů po půlnoci, výjimek kalendáře, konečné zastávky, správného seskupení stanovišť, simulovaného zrušení, přímé predikce, odhadu, zastaralé GPS a normalizace skutečných ID KORDIS.
- Monkey C SDK 9.3.1 obecný build proběhl úspěšně; chyběl autorizovaný profil Forerunner 955 v SDK Manageru. Proto zatím nebylo možné sestavit ověřený zařízení-specifický PRG, spustit simulátor 955 ani změřit spotřebu na hodinkách. Neověřený generický PRG není v balíčku.
- Veřejný HTTPS backend zatím není nasazen. Konečné ověření na reálných hodinkách je nezbytné, zejména připojení k telefonu, získání GPS, české znaky, menu a rozměry Glance.
- `preview.png` je ilustrace připravovaného rozhraní (demo data), nikoliv screenshot z hodinek nebo živé odjezdy.

## Zdroje a atribuce

Data: **Statutární město Brno, KORDIS JMK — data.brno.cz**.
- https://www.arcgis.com/home/item.html?id=379d2e9a7907460c8ca7fda1f3e84328
- https://kordis-jmk.cz/gtfs/gtfs.zip
- https://kordis-jmk.cz/gtfs/gtfsReal.dat
- https://developer.garmin.com/connect-iq/compatible-devices

Projekt je samostatný prototyp, není oficiální aplikací KORDIS ani Garmin. Žádná grafika, ikony ani kód existující aplikace Odjezdy nebyly použity.
