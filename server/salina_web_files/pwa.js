"use strict";
(() => {
  const button = document.getElementById("install-app");
  const dialog = document.getElementById("install-dialog");
  const instructions = document.getElementById("install-instructions");
  const banner = document.getElementById("offline-banner");
  let deferredPrompt = null;
  let installed = false;
  const standalone = () => window.matchMedia("(display-mode: standalone)").matches || navigator.standalone === true;
  function syncButton() { button.hidden = installed || standalone(); }
  function syncNetwork() { banner.hidden = navigator.onLine !== false; }
  function showInstructions() {
    instructions.replaceChildren();
    const ua = navigator.userAgent || "";
    const ios = /iPad|iPhone|iPod/.test(ua) || (/Macintosh/.test(ua) && navigator.maxTouchPoints > 1);
    const android = /Android/.test(ua);
    const steps = ios ? [
      "Otevři tuto stránku v Safari.",
      "Klepni na Sdílet (šipka z rámečku).",
      "Vyber Přidat na plochu, případně zapni Otevřít jako webovou aplikaci, a potvrď."
    ] : android ? [
      "Otevři nabídku prohlížeče (tři tečky).",
      "Vyber Nainstalovat aplikaci nebo Přidat na plochu.",
      "Potvrď instalaci."
    ] : [
      "V Chrome nebo Edge najdi ikonu instalace v adresním řádku, případně otevři nabídku prohlížeče.",
      "Vyber Nainstalovat stránku jako aplikaci.",
      "Ve podporovaných verzích Safari můžeš použít Soubor → Přidat do Docku."
    ];
    const list = document.createElement("ol");
    for (const step of steps) {
      const item = document.createElement("li"); item.textContent = step; list.append(item);
    }
    instructions.append(list);
    if (typeof dialog.showModal === "function") {
      if (!dialog.open) dialog.showModal();
    } else dialog.setAttribute("open", "");
  }
  window.addEventListener("beforeinstallprompt", event => {
    event.preventDefault();
    deferredPrompt = event;
    syncButton();
  });
  window.addEventListener("appinstalled", () => {
    deferredPrompt = null;
    installed = true;
    syncButton();
  });
  button.addEventListener("click", async () => {
    if (deferredPrompt) {
      const prompt = deferredPrompt;
      deferredPrompt = null;
      try {
        await prompt.prompt();
        const choice = await prompt.userChoice;
        if (choice && choice.outcome === "accepted") installed = true;
        syncButton();
      } catch (_) {showInstructions();}
    } else showInstructions();
  });
  document.getElementById("install-close").addEventListener("click", () => {
    if (typeof dialog.close === "function") dialog.close();
    else dialog.removeAttribute("open");
  });
  window.addEventListener("online", syncNetwork);
  window.addEventListener("offline", syncNetwork);
  const media = window.matchMedia("(display-mode: standalone)");
  if (media.addEventListener) media.addEventListener("change", syncButton);
  else if (media.addListener) media.addListener(syncButton);
  syncButton();
  syncNetwork();
  if ("serviceWorker" in navigator && window.isSecureContext) {
    navigator.serviceWorker.register("/sw.js", {scope: "/", updateViaCache: "none"}).catch(error => {
      console.warn("Šalina Live: offline režim se nepodařilo aktivovat.", error);
    });
  }
})();
