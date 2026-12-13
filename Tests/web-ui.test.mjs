import assert from 'node:assert/strict';
import test from 'node:test';
import { initializeNavigation, initializeGallery } from '../src/ui.js';

// Minimal DOM fixture: assertions exercise disclosure/gallery behavior without a browser dependency.
class Element {
  constructor(tag = 'div', classes = '') {
    this.tag = tag;
    this.children = [];
    this.parent = null;
    this.dataset = {};
    this.attributes = new Map();
    this.listeners = new Map();
    this.className = classes;
  }
  set className(value) {
    this.classes = new Set(value.split(/\s+/).filter(Boolean));
    this.classList = {
      contains: (name) => this.classes.has(name),
      toggle: (name, active) => active ? this.classes.add(name) : this.classes.delete(name),
    };
  }
  setAttribute(name, value) { this.attributes.set(name, value); }
  getAttribute(name) { return this.attributes.get(name) ?? null; }
  set href(value) { this.setAttribute('href', value); }
  get href() { return this.getAttribute('href'); }
  addEventListener(name, listener) {
    const listeners = this.listeners.get(name) ?? [];
    listeners.push(listener);
    this.listeners.set(name, listeners);
  }
  dispatch(name, properties = {}) {
    const event = { target: this, preventDefault() { this.defaultPrevented = true; }, ...properties };
    this.listeners.get(name)?.forEach((listener) => listener(event));
    return event;
  }
  append(element) { this.insertBefore(element, null); }
  insertBefore(element, before) {
    const index = before ? this.children.indexOf(before) : this.children.length;
    this.children.splice(index, 0, element);
    element.parent = this;
    element.document = this.document;
  }
  contains(element) {
    return element === this || this.children.some((child) => child.contains(element));
  }
  closest(tag) {
    return this.tag === tag ? this : this.parent?.closest(tag) ?? null;
  }
  querySelectorAll(selector) {
    return this.children.flatMap((child) => [
      ...(child.matches(selector) ? [child] : []), ...child.querySelectorAll(selector),
    ]);
  }
  querySelector(selector) { return this.querySelectorAll(selector)[0] ?? null; }
  matches(selector) {
    if (selector.startsWith('.')) return this.classes.has(selector.slice(1));
    if (selector.startsWith('[data-')) {
      const key = selector.slice(6, -1).replace(/-([a-z])/g, (_, letter) => letter.toUpperCase());
      return Object.hasOwn(this.dataset, key);
    }
    return this.tag === selector;
  }
  focus() { this.document.activeElement = this; }
}

function fixture() {
  const document = new Element('document');
  document.document = document;
  document.createElement = (tag) => {
    const element = new Element(tag);
    element.document = document;
    return element;
  };
  const viewport = new Element();
  const window = { matchMedia: () => viewport };
  return { document, window, viewport };
}

function navigationFixture() {
  const result = fixture();
  const navigation = result.document.createElement('nav');
  navigation.className = 'topbar';
  const links = result.document.createElement('div');
  links.className = 'navlinks';
  links.append(result.document.createElement('a'));
  result.document.append(navigation);
  navigation.append(links);
  initializeNavigation(result.document, result.window);
  return { ...result, navigation, links, button: navigation.querySelector('.nav-toggle') };
}

test('mobile navigation opens and Escape closes it while restoring focus', () => {
  const { navigation, links, button, document } = navigationFixture();
  assert.equal(button.getAttribute('aria-controls'), links.id);
  assert.equal(button.getAttribute('aria-expanded'), 'false');
  button.dispatch('click');
  assert.equal(navigation.dataset.menuOpen, 'true');
  assert.equal(button.getAttribute('aria-expanded'), 'true');
  const event = navigation.dispatch('keydown', { key: 'Escape', target: links.children[0] });
  assert.equal(event.defaultPrevented, true);
  assert.equal(button.getAttribute('aria-expanded'), 'false');
  assert.equal(document.activeElement, button);
});

test('navigation closes on outside click, keyboard focus leaving, link selection, and resize', () => {
  const { navigation, links, button, document, viewport } = navigationFixture();
  button.dispatch('click');
  document.dispatch('click', { target: links.children[0] });
  assert.equal(button.getAttribute('aria-expanded'), 'true', 'inside clicks do not dismiss the disclosure prematurely');
  document.dispatch('click', { target: document.createElement('main') });
  assert.equal(button.getAttribute('aria-expanded'), 'false');
  button.dispatch('click');
  navigation.dispatch('focusout', { relatedTarget: document.createElement('footer') });
  assert.equal(button.getAttribute('aria-expanded'), 'false');
  button.dispatch('click');
  links.dispatch('click', { target: links.children[0] });
  assert.equal(button.getAttribute('aria-expanded'), 'false');
  button.dispatch('click');
  viewport.dispatch('change');
  assert.equal(button.getAttribute('aria-expanded'), 'false');
});

test('each page navigation gets its own controlled region', () => {
  const { document, window } = fixture();
  for (let index = 0; index < 2; index++) {
    const nav = document.createElement('nav');
    nav.className = 'topbar';
    const links = document.createElement('div');
    links.className = 'navlinks';
    nav.append(links);
    document.append(nav);
  }
  initializeNavigation(document, window);
  const buttons = document.querySelectorAll('.nav-toggle');
  assert.notEqual(buttons[0].getAttribute('aria-controls'), buttons[1].getAttribute('aria-controls'));
});

function galleryFixture() {
  const { document } = fixture();
  function add(parent, tag, dataset = {}, classes = '') {
    const element = document.createElement(tag);
    element.dataset = dataset;
    element.className = classes;
    parent.append(element);
    return element;
  }
  const hero = add(document, 'a', { zoom: '' });
  hero.href = '/assets/0.4.0/phone-library.webp';
  const gallery = add(document, 'section', { gallery: '' });
  const tabs = ['Mac', 'iPhone', 'iPad'].map((device) =>
    add(gallery, 'button', { device }, 'gallery-tab')
  );
  const description = add(gallery, 'p', { description: '' });
  const stage = add(gallery, 'a', { zoom: '' }, 'gallery-stage');
  const image = add(stage, 'img', { galleryImage: '' });
  const dialog = add(document, 'dialog');
  dialog.open = false;
  dialog.showModal = () => { dialog.open = true; };
  dialog.close = () => { dialog.open = false; };
  const close = add(dialog, 'button', { close: '' });
  const original = add(dialog, 'a', { original: '' });
  const enlarged = add(original, 'img');
  for (const region of [gallery, dialog]) {
    add(region, 'button', { prev: '' });
    add(region, 'span', { caption: '' });
    add(region, 'button', { next: '' });
  }
  initializeGallery(document);

  function checkShot(device, file, alt, position) {
    const src = `/assets/0.4.0/${file}.webp`;
    for (const tab of tabs) {
      const active = tab.dataset.device === device;
      assert.equal(tab.getAttribute('aria-pressed'), String(active));
      assert.equal(tab.classList.contains('active'), active);
    }
    assert.equal(image.src, src);
    assert.match(image.alt, alt);
    assert.equal(stage.href, src);
    assert.equal(original.href, src);
    assert.equal(enlarged.src, src);
    assert.equal(enlarged.alt, image.alt);
    const caption = gallery.querySelector('[data-caption]').textContent;
    assert.ok(caption.endsWith(` · ${position} / 10`));
    assert.equal(dialog.querySelector('[data-caption]').textContent, `${device} · ${caption}`);
  }
  return { hero, gallery, tabs, description, stage, dialog, close, enlarged, checkShot };
}

test('device tabs select the first matching screenshot and update the device description', () => {
  const { tabs, description, checkShot } = galleryFixture();
  checkShot('Mac', 'mac-editor', /Markdown/, 1);
  assert.match(description.textContent, /Markdown/);
  tabs[1].dispatch('click');
  checkShot('iPhone', 'phone-library', /iPhone.*search/, 5);
  assert.match(description.textContent, /automatically/);
  tabs[2].dispatch('click');
  checkShot('iPad', 'pad-editor', /iPad.*notes/, 9);
  assert.match(description.textContent, /iPad/);
  tabs[0].dispatch('click');
  checkShot('Mac', 'mac-editor', /Markdown/, 1);
});

test('previous and next wrap across device boundaries and arrow keys navigate the gallery', () => {
  const { gallery, checkShot } = galleryFixture();
  gallery.querySelector('[data-prev]').dispatch('click');
  checkShot('iPad', 'pad-settings', /location picker/, 10);
  gallery.querySelector('[data-next]').dispatch('click');
  checkShot('Mac', 'mac-editor', /Markdown/, 1);
  assert.ok(gallery.dispatch('keydown', { key: 'ArrowRight' }).defaultPrevented);
  checkShot('Mac', 'mac-create', /4 MiB/, 2);
  assert.ok(!gallery.dispatch('keydown', { key: 'Tab' }).defaultPrevented);
  checkShot('Mac', 'mac-create', /4 MiB/, 2);
  assert.ok(gallery.dispatch('keydown', { key: 'ArrowLeft' }).defaultPrevented);
  checkShot('Mac', 'mac-editor', /Markdown/, 1);
});

test('hero and gallery links open the dialog and both views track dialog navigation', () => {
  const { hero, stage, dialog, close, enlarged, checkShot } = galleryFixture();
  assert.ok(hero.dispatch('click').defaultPrevented);
  assert.equal(dialog.open, true);
  checkShot('iPhone', 'phone-library', /iPhone.*search/, 5);
  dialog.querySelector('[data-next]').dispatch('click');
  checkShot('iPhone', 'phone-editor', /harbor walk/, 6);
  dialog.querySelector('[data-prev]').dispatch('click');
  assert.ok(dialog.dispatch('keydown', { key: 'ArrowLeft' }).defaultPrevented);
  checkShot('Mac', 'mac-light', /light theme/, 4);
  assert.ok(dialog.dispatch('keydown', { key: 'ArrowRight' }).defaultPrevented);
  checkShot('iPhone', 'phone-library', /iPhone.*search/, 5);
  dialog.dispatch('click', { target: enlarged });
  assert.equal(dialog.open, true);
  close.dispatch('click');
  assert.equal(dialog.open, false);
  assert.ok(stage.dispatch('click').defaultPrevented);
  assert.equal(dialog.open, true);
  checkShot('iPhone', 'phone-library', /iPhone.*search/, 5);
  dialog.dispatch('click');
  assert.equal(dialog.open, false);
});

test('zoom links retain normal link behavior for modified clicks and unsupported dialogs', () => {
  const { hero, dialog, checkShot } = galleryFixture();
  for (const modifier of ['metaKey', 'ctrlKey', 'shiftKey']) {
    assert.ok(!hero.dispatch('click', { [modifier]: true }).defaultPrevented);
    assert.equal(dialog.open, false);
  }
  delete dialog.showModal;
  assert.ok(!hero.dispatch('click').defaultPrevented);
  checkShot('Mac', 'mac-editor', /Markdown/, 1);
});

test('pages without a gallery or navigation can initialize safely', () => {
  const { document, window } = fixture();
  assert.doesNotThrow(() => initializeGallery(document));
  assert.doesNotThrow(() => initializeNavigation(document, window));
});
