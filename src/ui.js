export function initializeNavigation(document, window) {
  document.querySelectorAll('.topbar').forEach((navigation, index) => {
    const links = navigation.querySelector('.navlinks');
    if (!links) return;

    const button = document.createElement('button');
    button.type = 'button';
    button.className = 'nav-toggle';
    button.textContent = 'Menu';
    links.id ||= `navigation-links-${index}`;
    button.setAttribute('aria-controls', links.id);
    button.setAttribute('aria-expanded', 'false');
    navigation.insertBefore(button, links);
    navigation.dataset.collapsible = 'true';

    const setOpen = (open, restoreFocus = false) => {
      navigation.dataset.menuOpen = String(open);
      button.setAttribute('aria-expanded', String(open));
      if (restoreFocus) button.focus();
    };

    button.addEventListener('click', () => {
      setOpen(button.getAttribute('aria-expanded') !== 'true');
    });
    navigation.addEventListener('keydown', (event) => {
      if (event.key === 'Escape' && button.getAttribute('aria-expanded') === 'true') {
        event.preventDefault();
        setOpen(false, true);
      }
    });
    links.addEventListener('click', (event) => {
      if (event.target.closest('a')) setOpen(false, true);
    });
    document.addEventListener('click', (event) => {
      if (!navigation.contains(event.target)) setOpen(false, links.contains(document.activeElement));
    });
    navigation.addEventListener('focusout', (event) => {
      if (!navigation.contains(event.relatedTarget)) setOpen(false);
    });
    const mobileViewport = window.matchMedia('(max-width: 900px)');
    mobileViewport.addEventListener('change', () => {
      setOpen(false, mobileViewport.matches && links.contains(document.activeElement));
    });
    setOpen(false);
  });
}

const devices = {
  Mac: {
    description: 'Write and preview Markdown side by side. Keep a separate undo history for each document and edit ordinary files while your vault is locked.',
    shots: [
      ['mac-editor', 'Markdown and preview', 'Mac editor showing a Markdown document with a live preview and a separate vault in the sidebar'],
      ['mac-create', 'Creating a fixed-size vault', 'Mac vault setup with a 4 MiB image and an optional unlock check'],
      ['mac-note', 'An encrypted note', 'Field notebook open in the unlocked Mac vault'],
      ['mac-light', 'Light theme', 'Markdown field notes and the preview inspector in the Mac light theme'],
    ],
  },
  iPhone: {
    description: 'Search your vault and edit notes on the go. Qmacs saves changes automatically and locks the vault when the app moves into the background.',
    shots: [
      ['phone-library', 'Vault and search', 'The iPhone vault showing five notes and the search field'],
      ['phone-editor', 'Editing a note', 'A saved note about a harbor walk in the iPhone editor'],
      ['phone-create', 'Choosing a vault size', 'The iPhone create vault screen with a 4 MiB image selected'],
      ['phone-settings', 'Sync settings', 'Vault storage options including iCloud Drive, Git and other Files locations on iPhone'],
    ],
  },
  iPad: {
    description: 'Browse the note list alongside your writing. Use the same iCloud Drive vault as your Mac or choose a separate folder on your iPad.',
    shots: [
      ['pad-editor', 'Notes side by side', 'iPad split view with a list of notes and a field notebook open in the editor'],
      ['pad-settings', 'Sync settings', 'The vault location picker on iPad in light mode'],
    ],
  },
};

export function initializeGallery(document) {
  const gallery = document.querySelector('[data-gallery]');
  if (!gallery) return;

  const tabs = [...gallery.querySelectorAll('.gallery-tab')];
  const image = gallery.querySelector('[data-gallery-image]');
  const stage = gallery.querySelector('.gallery-stage');
  const dialog = document.querySelector('dialog');
  const original = dialog.querySelector('[data-original]');
  const enlarged = original.querySelector('img');
  const shots = Object.entries(devices).flatMap(([device, { shots }]) =>
    shots.map(([name, caption, alt]) => ({ device, src: '/assets/0.4.0/' + name + '.webp', caption, alt }))
  );
  let current = 0;

  const select = (index) => {
    current = (index + shots.length) % shots.length;
    const { device, src, caption, alt } = shots[current];
    tabs.forEach((tab) => {
      const active = tab.dataset.device === device;
      tab.classList.toggle('active', active);
      tab.setAttribute('aria-pressed', String(active));
    });

    gallery.querySelector('[data-description]').textContent = devices[device].description;
    stage.href = src;
    image.src = src;
    image.alt = alt;
    original.href = src;
    enlarged.src = src;
    enlarged.alt = alt;
    const counter = (current + 1) + ' / ' + shots.length;
    gallery.querySelector('[data-caption]').textContent = caption + ' · ' + counter;
    dialog.querySelector('[data-caption]').textContent = device + ' · ' + caption + ' · ' + counter;
  };

  tabs.forEach((tab) => {
    tab.addEventListener('click', () => select(shots.findIndex(({ device }) => device === tab.dataset.device)));
  });
  for (const region of [gallery, dialog]) {
    region.querySelector('[data-prev]').addEventListener('click', () => select(current - 1));
    region.querySelector('[data-next]').addEventListener('click', () => select(current + 1));
    region.addEventListener('keydown', (event) => {
      if (event.key !== 'ArrowLeft' && event.key !== 'ArrowRight') return;
      event.preventDefault();
      select(current + (event.key === 'ArrowRight' ? 1 : -1));
    });
  }

  document.querySelectorAll('[data-zoom]').forEach((link) => {
    link.addEventListener('click', (event) => {
      if (event.metaKey || event.ctrlKey || event.shiftKey || !dialog.showModal) return;
      const index = shots.findIndex(({ src }) => src === link.getAttribute('href'));
      if (index < 0) return;
      event.preventDefault();
      select(index);
      dialog.showModal();
    });
  });
  dialog.querySelector('[data-close]').addEventListener('click', () => dialog.close());
  dialog.addEventListener('click', (event) => {
    if (event.target === dialog) dialog.close();
  });
  select(0);
}
