// The page's theme and appearance: what the visitor chose last is applied before the first
// paint, and the Theme panel changes it. The colors themselves are in /themes.css.
// A classic script in the head, so that the page is never painted without the choice.
(function () {
  'use strict';

  // The app's themes in its menu order.
  const THEMES = [['system', 'System'], ['paper', 'Paper'], ['graphite', 'Graphite'], ['harbor', 'Harbor'], ['ledger', 'Ledger'], ['lichen', 'Lichen'], ['kiln', 'Kiln'], ['indigo', 'Indigo'], ['contrast', 'High Contrast']];
  // Each choice is an attribute on the root element, which the stylesheets select by.
  const CHOICES = [
    { name: 'appearance', options: [['auto', 'Auto'], ['light', 'Light'], ['dark', 'Dark']], usual: 'auto' },
    { name: 'theme', options: THEMES, usual: 'indigo' }
  ];
  const storageKey = (name) => `twin-panes:concept-${name}`;
  const root = document.documentElement;
  // Without scripts the page reads as a document; with them it is the mock.
  root.dataset.js = '';

  function apply(name, value) {
    root.dataset[name] = value;
    // Also colors the empty page the browser may show before the stylesheets arrive.
    if (name === 'appearance') document.querySelector('meta[name="color-scheme"]').content = value === 'auto' ? 'light dark' : value;
  }

  for (const { name, options, usual } of CHOICES) {
    let saved = null;
    try { saved = localStorage.getItem(storageKey(name)); } catch (_) {} // A browser can block storage.
    apply(name, options.some(([id]) => id === saved) ? saved : usual);
  }

  document.addEventListener('DOMContentLoaded', () => {
    for (const { name, options } of CHOICES) {
      const group = document.getElementById(`choose-${name}`);
      group.insertAdjacentHTML('beforeend', options.map(([id, label]) =>
        `<label><input type="radio" name="${name}" value="${id}"${id === root.dataset[name] ? ' checked' : ''}> ${label}</label>`).join(''));
      group.addEventListener('change', (e) => {
        apply(name, e.target.value);
        // With storage blocked, the choice lasts until the page is left.
        try { localStorage.setItem(storageKey(name), e.target.value); } catch (_) {}
      });
    }
    // Without this script there is nothing to choose from.
    document.getElementById('theme-button').hidden = false;
  });
})();
