function retryAssetUrl(source) {
  const url = new URL(source, document.baseURI);
  url.searchParams.set("retry", String(Date.now()));
  return url.href;
}

const mcpMenu = document.querySelector(".home-mcp");
if (mcpMenu) {
  const toggle = mcpMenu.querySelector(".home-mcp__toggle");
  const panel = mcpMenu.querySelector("#home-mcp-panel");
  const url = mcpMenu.querySelector("#home-mcp-url");
  const copy = mcpMenu.querySelector(".home-mcp__copy");
  const status = mcpMenu.querySelector(".home-mcp__status");

  function setMenuOpen(open) {
    panel.hidden = !open;
    toggle.setAttribute("aria-expanded", String(open));
    if (open) {
      const trigger = toggle.getBoundingClientRect();
      const navBottom = document.querySelector(".site-nav-shell")?.getBoundingClientRect().bottom ?? 0;
      const spaceBelow = window.innerHeight - trigger.bottom;
      const spaceAbove = trigger.top - navBottom;
      panel.classList.toggle("home-mcp__panel--above",
        spaceBelow < panel.offsetHeight + 12 && spaceAbove > spaceBelow);
    } else {
      status.hidden = true;
      status.textContent = "";
    }
  }

  toggle.hidden = false;
  toggle.addEventListener("click", () => setMenuOpen(panel.hidden));
  copy.addEventListener("click", async () => {
    try {
      await navigator.clipboard.writeText(url.value);
      status.hidden = false;
      status.textContent = "URL copiada.";
    } catch {
      url.focus();
      url.select();
      status.hidden = false;
      status.textContent = "URL selecionada. Copie pelo menu do navegador ou com Ctrl+C / ⌘C.";
    }
  });
  document.addEventListener("keydown", (event) => {
    if (event.key === "Escape" && !panel.hidden && mcpMenu.contains(document.activeElement)) {
      setMenuOpen(false);
      toggle.focus();
    }
  });
  document.addEventListener("click", (event) => {
    if (!panel.hidden && !mcpMenu.contains(event.target)) setMenuOpen(false);
  });
}

for (const button of document.querySelectorAll(".user-card__preview")) {
  const image = button.querySelector("[data-preview-src]");
  const status = button.querySelector(".user-card__preview-status");

  let attempts = 0;

  function loadPreview() {
    if (image.hasAttribute("src")) return;

    attempts = 0;
    image.hidden = true;
    status.textContent = "Carregando prévia…";
    status.hidden = false;
    image.src = image.dataset.previewSrc;
  }

  button.addEventListener("pointerenter", loadPreview);
  button.addEventListener("focus", loadPreview);
  button.addEventListener("click", () => {
    button.focus({ preventScroll: true });
    loadPreview();
  });

  image.addEventListener("load", () => {
    image.hidden = false;
    status.hidden = true;

    if (button.classList.contains("user-card__preview--zoom")) {
      const viewport = image.parentElement;
      viewport.scrollLeft = Math.min((viewport.scrollWidth - viewport.clientWidth) / 2, image.clientWidth / 5);
    }
  });

  image.addEventListener("error", () => {
    if (attempts === 0) {
      attempts++;
      image.src = retryAssetUrl(image.dataset.previewSrc);
      return;
    }
    if (attempts === 1 && image.dataset.previewFallback) {
      attempts++;
      image.src = image.dataset.previewFallback;
      return;
    }

    image.removeAttribute("src");
    status.textContent = "Não foi possível carregar a prévia. Tente novamente.";
  });
}

if (typeof window.PetiteVue?.createApp === "function") {
  mountTideConsole();
} else {
  const retry = document.createElement("script");
  retry.src = retryAssetUrl(document.getElementById("home-petite-vue").src);
  retry.addEventListener("load", () => {
    if (typeof window.PetiteVue?.createApp === "function") mountTideConsole();
  }, { once: true });
  document.head.append(retry);
}

function mountTideConsole() {
  const { createApp } = PetiteVue;
  const endpointOptions = [
    {
      title: 'Estados disponíveis',
      path: '/api/v2/states'
    },
    {
      title: 'Portos por estado',
      path: '/api/v2/harbor_names/pb'
    },
    {
      title: 'Dados do porto',
      path: '/api/v2/harbors/[pb01]'
    },
    {
      title: 'Tábua de maré',
      path: '/api/v2/tabua-mare/pb01/1/[1,2,3]'
    },
    {
      title: 'Tábua mais próxima',
      path: '/api/v2/geo-tabua-mare/[-7.11509,-34.864]/pb/1/[1,2,3]'
    },
    {
      title: 'Porto mais próximo no estado',
      path: '/api/v2/nearested-harbor/pb/[-7.11509,-34.864]'
    },
    {
      title: 'Porto mais próximo',
      path: '/api/v2/nearest-harbor-independent-state/[-7.11509,-34.864]'
    }
  ];
  createApp({
    billing: 'monthly',
    endpoints: endpointOptions,
    selectedEndpoint: endpointOptions[0],
    requestState: 'idle',
    responseText: '{\n  "pronto": true,\n  "mensagem": "Clique em Executar para consultar a API"\n}',
    statusLabel: 'pronto',
    responseTimeLabel: 'tempo —',
    tideFrame: 0,
    tideOffset: 0,
    tideLastFrame: 0,
    tideSettlingAt: 0,
    selectEndpoint(endpoint, event) {
      this.selectedEndpoint = endpoint;
      this.requestState = 'idle';
      this.statusLabel = 'pronto';
      this.responseText = '{\n  "pronto": true,\n  "mensagem": "Clique em Executar para consultar a API"\n}';
      this.responseTimeLabel = 'tempo —';
      cancelAnimationFrame(this.tideFrame);
      this.tideLastFrame = 0;
      this.tideSettlingAt = 0;
      event.currentTarget.closest('details').open = false;
    },
    startTide() {
      cancelAnimationFrame(this.tideFrame);
      if (window.matchMedia('(prefers-reduced-motion: reduce)').matches) return;
      this.tideLastFrame = 0;
      this.tideSettlingAt = 0;
      this.tideFrame = requestAnimationFrame((now) => this.moveTide(now));
    },
    moveTide(now) {
      const elapsed = this.tideLastFrame ? Math.min(now - this.tideLastFrame, 32) : 0;
      const settlingProgress = this.tideSettlingAt
        ? Math.min((now - this.tideSettlingAt) / 2400, 1)
        : 0;
      const speed = this.tideSettlingAt ? Math.pow(1 - settlingProgress, 3) : 1;
      this.tideOffset += elapsed * speed;
      this.tideLastFrame = now;

      const waves = document.querySelectorAll('.tide-wave');
      if (waves.length === 3) {
        waves[0].style.backgroundPositionX = (-this.tideOffset * 0.2) + 'px';
        waves[1].style.backgroundPositionX = (this.tideOffset * 0.28) + 'px';
        waves[2].style.backgroundPositionX = (-this.tideOffset * 0.16) + 'px';
      }
      const boat = document.querySelector('.tide-boat');
      if (boat) {
        const bob = Math.sin(this.tideOffset / 115);
        boat.style.setProperty('--tide-bob', (-1 - bob * 3) + 'px');
        boat.style.setProperty('--tide-roll', (bob * 3) + 'deg');
      }

      if (settlingProgress < 1) {
        this.tideFrame = requestAnimationFrame((nextNow) => this.moveTide(nextNow));
      }
    },
    settleTide() {
      if (window.matchMedia('(prefers-reduced-motion: reduce)').matches) return;
      this.tideSettlingAt = performance.now();
    },
    async runDemo() {
      const startedAt = performance.now();
      this.requestState = 'loading';
      this.statusLabel = 'consultando';
      this.responseTimeLabel = 'tempo …';
      this.responseText = '{\n  "carregando": true\n}';
      requestAnimationFrame(() => this.startTide());
      try {
        const response = await fetch(this.selectedEndpoint.path, { credentials: 'same-origin' });
        const body = await response.json();
        this.responseText = JSON.stringify(body, null, 2);
        this.requestState = response.ok ? 'success' : 'error';
        this.statusLabel = response.ok ? response.status + ' sucesso' : response.status + ' erro';
      } catch (error) {
        this.requestState = 'error';
        this.statusLabel = 'falha de rede';
        this.responseText = JSON.stringify({ error: { message: error.message } }, null, 2);
      } finally {
        this.responseTimeLabel = 'tempo ' + Math.max(1, Math.round(performance.now() - startedAt)) + ' ms';
        requestAnimationFrame(() => this.settleTide());
      }
    }
  }).mount();
}
