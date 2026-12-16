// The complete manual and shortcut links work independently of search.
// Download the local index only once a reader types, and keep queries in this page.
(() => {
  const search = document.querySelector('.doc-search');
  const input = search.querySelector('input');
  const status = search.querySelector('[role=status]');
  const results = search.querySelector('ul');
  let index;
  let revision = 0;

  async function loadIndex() {
    const response = await fetch('/docs/search.json');
    if (!response.ok) throw new Error('Unable to load the manual');
    return response.json();
  }

  function rank(topic, terms) {
    const heading = topic.title.toLowerCase();
    const guide = topic.guide.toLowerCase();
    const body = topic.text.toLowerCase();
    let score = 0;
    for (const term of terms) {
      if (heading.includes(term)) score += 10;
      else if (guide.includes(term)) score += 4;
      else if (body.includes(term)) score += 1;
      else return 0;
    }
    return score;
  }

  async function update() {
    const id = ++revision;
    const words = input.value.trim().toLowerCase();
    results.replaceChildren();
    results.hidden = true;
    status.textContent = '';
    if (!words) return;

    if (!index) {
      status.textContent = 'Loading the manual…';
      index = loadIndex();
    }
    let topics;
    try {
      topics = await index;
    } catch {
      if (id === revision) {
        index = null;
        status.textContent = 'Search is unavailable. Browse the guides below or try again.';
      }
      return;
    }
    if (id !== revision) return;
    const terms = words.split(/\s+/);
    const matches = topics.map(topic => ({topic, score: rank(topic, terms)}))
      .filter(match => match.score > 0).sort((a, b) => b.score - a.score);
    const shown = matches.slice(0, 10);
    for (const {topic} of shown) {
      const item = document.createElement('li');
      const link = document.createElement('a');
      link.href = topic.href;
      link.textContent = topic.title;
      if (topic.title !== topic.guide) {
        const guide = document.createElement('span');
        guide.textContent = topic.guide;
        link.append(' ', guide);
      }
      item.append(link);
      results.append(item);
    }
    results.hidden = shown.length === 0;
    if (!shown.length) status.textContent = 'No matching sections. Try fewer words.';
    else if (matches.length > shown.length) status.textContent = 'Showing the first 10 of ' + matches.length + ' sections.';
    else status.textContent = shown.length + (shown.length === 1 ? ' matching section.' : ' matching sections.');
  }

  input.addEventListener('input', update);
  search.hidden = false;
  if (input.value) update();
})();
