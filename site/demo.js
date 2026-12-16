// A local example. These buttons only change the text of the sample card.
(() => {
  const card = document.getElementById('demo');
  const badge = card.querySelector('.badge');
  const caption = document.getElementById('demo-caption');
  const waiting = document.getElementById('waiting');
  const decisions = card.querySelectorAll('[data-answer]');
  const replay = document.getElementById('replay');
  const prompt = 'Try Approve or Deny. This demo runs no commands.';

  function show(answer) {
    const done = Boolean(answer);
    badge.textContent = answer || 'Needs approval';
    card.classList.toggle('session--ask', !done);
    card.querySelector('.timer').hidden = done;
    waiting.textContent = done ? 'All clear' : '1 needs you';
    caption.textContent = done ? answer + ' in the demo. No command ran.' : prompt;
    for (const button of decisions) button.hidden = done;
    replay.hidden = !done;
    (done ? replay : decisions[0]).focus({preventScroll: true});
  }

  for (const button of decisions) {
    button.addEventListener('click', () => show(button.dataset.answer));
  }
  replay.addEventListener('click', () => show(''));
  caption.textContent = prompt;
  card.querySelector('.choices').hidden = false;
})();

// Leave the commands readable and selectable without clipboard access.
(() => {
  const copy = document.getElementById('copy-commands');
  if (!navigator.clipboard?.writeText) return;
  const code = document.getElementById('install-commands');
  const status = document.getElementById('copy-status');
  copy.hidden = false;
  copy.addEventListener('click', async () => {
    try {
      await navigator.clipboard.writeText(code.textContent);
      status.textContent = 'Copied. Paste into Terminal to build and open Wingmirror.';
    } catch {
      window.getSelection().selectAllChildren(code);
      status.textContent = 'Commands selected. Press ⌘C to copy.';
    }
  });
})();

// Keep the original full-size links usable without scripts and on modified clicks.
(() => {
  const video = document.getElementById('tour-video');
  const still = document.getElementById('tour-still');
  const caption = document.querySelector('.tour-caption [role="status"]');
  const open = document.querySelector('.tour-caption a');
  const description = document.querySelector('.tour-description');
  const views = document.querySelectorAll('.tour-views a');
  const videoCaption = caption.textContent;

  for (const view of views) {
    view.addEventListener('click', event => {
      if (event.metaKey || event.ctrlKey || event.shiftKey || event.altKey || event.button !== 0) return;
      if (view.hasAttribute('aria-current')) {
        if (!view.dataset.description) {
          event.preventDefault();
          video.focus({preventScroll: true});
          if (video.paused) video.play().catch(() => { open.focus(); });
        }
        return;
      }
      event.preventDefault();
      for (const link of views) link.removeAttribute('aria-current');
      view.setAttribute('aria-current', 'true');
      const text = view.dataset.description;
      if (text) {
        video.pause();
        still.href = view.href;
        still.querySelector('img').alt = text;
        still.querySelector('img').src = view.href;
      }
      video.hidden = description.hidden = Boolean(text);
      still.hidden = !text;
      caption.textContent = text || videoCaption;
      open.href = text ? view.href : video.src;
      open.firstChild.textContent = text ? 'View full size ' : 'Open video ';
    });
  }
})();
