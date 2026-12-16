// A local example. These buttons only change the text of the sample card.
(() => {
  const card = document.getElementById('demo');
  const badge = card.querySelector('.badge');
  const caption = document.getElementById('demo-caption');
  const waiting = document.getElementById('waiting');
  const decisions = card.querySelectorAll('[data-answer]');
  const replay = document.getElementById('replay');
  const prompt = 'Try Approve or Deny. This is a demo.';

  const result = document.createElement('strong');
  result.hidden = true;
  card.querySelector('.s-what').append(result);

  function show(answer) {
    const done = Boolean(answer);
    badge.textContent = answer || 'Needs approval';
    card.classList.toggle('session--ask', !done);
    card.querySelector('.timer').hidden = done;
    waiting.textContent = done ? 'All clear' : '1 needs you';
    const allowed = answer === 'Approved';
    card.querySelector('.demo-question').textContent = done
      ? (allowed ? 'The new button reads' : 'The button still reads')
      : 'Change the button text?';
    card.querySelector('.wording').hidden = done;
    result.textContent = allowed ? 'Add to basket' : 'Buy';
    result.hidden = !done;
    caption.textContent = done
      ? (allowed ? 'In this demo, Claude Code makes the change.' : 'In this demo, Claude Code leaves the button alone.')
      : prompt;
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

// Ordinary clicks stay in the gallery. Keep the asset URLs for modified clicks,
// browsers without dialog support and visitors who have disabled scripts.
(() => {
  const video = document.getElementById('tour-video');
  const still = document.getElementById('tour-still');
  const caption = document.querySelector('.tour-caption [role="status"]');
  const expand = document.querySelector('.tour-caption a');
  const description = document.querySelector('.tour-description');
  const [tour, ...photos] = document.querySelectorAll('.tour-views a');
  const videoCaption = caption.textContent;
  const viewer = document.getElementById('tour-viewer');
  const stage = document.getElementById('viewer-stage');
  const screenshot = document.getElementById('viewer-image');
  const desk = document.querySelector('.edge-photo button');
  let image = screenshot;
  const zoom = document.getElementById('viewer-zoom');
  const supportsViewer = typeof viewer.showModal === 'function';
  let current = tour;
  let opener;

  function select(view) {
    current.removeAttribute('aria-current');
    current = view;
    current.setAttribute('aria-current', 'true');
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
    expand.href = text ? view.href : video.src;
    expand.firstChild.textContent = text ? (supportsViewer ? 'Enlarge image ' : 'View full size ') : 'Open video ';
    expand.lastElementChild.textContent = text && supportsViewer ? '⤢' : '↗';
    if (text && supportsViewer) expand.setAttribute('aria-haspopup', 'dialog');
    else expand.removeAttribute('aria-haspopup');
  }

  function setZoom(on, point) {
    const box = image.getBoundingClientRect();
    const x = point ? (point.clientX - box.left) / box.width : 0;
    const y = point ? (point.clientY - box.top) / box.height : 0;
    stage.classList.toggle('zoomed', on);
    zoom.querySelector('span').textContent = on ? 'Fit' : 'Zoom in';
    stage.tabIndex = on ? 0 : -1;
    stage.scrollLeft = on ? image.clientWidth * x - stage.clientWidth / 2 : 0;
    stage.scrollTop = on ? image.clientHeight * y - stage.clientHeight / 2 : 0;
  }

  function showPhoto(index) {
    const view = photos[(index + photos.length) % photos.length];
    setZoom(false);
    image.src = view.href;
    image.alt = view.dataset.description;
    document.getElementById('viewer-caption').textContent = view.dataset.description;
    document.getElementById('viewer-name').textContent = view.textContent;
    document.getElementById('viewer-count').textContent = (photos.indexOf(view) + 1) + ' / ' + photos.length;
    if (view !== current) select(view);
  }

  function activate(event) {
    if (event.metaKey || event.ctrlKey || event.shiftKey || event.altKey || event.button !== 0) return;
    const link = event.currentTarget;
    if (link === tour && current === tour) {
      event.preventDefault();
      video.focus({preventScroll: true});
      if (video.paused) video.play().catch(() => expand.focus());
    } else if (link === tour || (photos.includes(link) && link !== current)) {
      event.preventDefault();
      select(link);
    } else if (supportsViewer && current !== tour) {
      event.preventDefault();
      opener = link;
      showPhoto(photos.indexOf(current));
      viewer.showModal();
    }
  }

  for (const link of [tour, ...photos, still, expand]) link.addEventListener('click', activate);
  if (!supportsViewer) return;
  still.setAttribute('aria-haspopup', 'dialog');
  // The desk has its own aspect ratio. Keep the tour's current tab intact.
  if (desk) {
    desk.hidden = false;
    desk.addEventListener('click', () => {
      opener = desk;
      image = document.querySelector('.edge-photo .edge-frame').cloneNode(true);
      screenshot.hidden = true;
      stage.append(image);
      viewer.classList.add('desk-view');
      stage.setAttribute('aria-label', 'Desk setup');
      document.getElementById('viewer-name').textContent = 'Corsair Xeneon Edge';
      document.getElementById('viewer-caption').textContent = 'Desk mockup with Wingmirror in demo mode. Tap on the Edge or click in a Mac window.';
      viewer.showModal();
    });
  }
  const step = delta => {
    if (opener !== desk) showPhoto(photos.indexOf(current) + delta);
  };
  document.getElementById('viewer-previous').addEventListener('click', () => step(-1));
  document.getElementById('viewer-next').addEventListener('click', () => step(1));
  document.getElementById('viewer-close').addEventListener('click', () => viewer.close());
  viewer.addEventListener('close', () => {
    setZoom(false);
    if (opener === desk) {
      image.remove();
      image = screenshot;
      screenshot.hidden = false;
      viewer.classList.remove('desk-view');
      stage.setAttribute('aria-label', 'Screenshot');
    }
    (photos.includes(opener) ? current : opener).focus({preventScroll: true});
  });
  viewer.addEventListener('click', event => {
    if (event.target === viewer) viewer.close();
  });
  viewer.addEventListener('keydown', event => {
    if (event.altKey || event.ctrlKey || event.metaKey) return;
    // A focused, magnified image uses native keyboard scrolling.
    if (event.target === stage && stage.classList.contains('zoomed')) return;
    if (event.key === 'ArrowLeft' || event.key === 'ArrowRight') {
      event.preventDefault();
      step(event.key === 'ArrowLeft' ? -1 : 1);
    }
  });

  // Swipe between fitted images. At full size, leave touch panning to the
  // browser and allow a mouse or pen to drag the image as well.
  const magnified = () => stage.classList.contains('zoomed');
  zoom.addEventListener('click', () => setZoom(!magnified()));
  let start;
  stage.addEventListener('pointerdown', event => {
    if (!event.isPrimary || event.button !== 0) {
      start = null;
      return;
    }
    start = {x: event.clientX, y: event.clientY, left: stage.scrollLeft, top: stage.scrollTop};
    stage.setPointerCapture(event.pointerId);
  });
  stage.addEventListener('pointermove', event => {
    if (!start || !magnified() || event.pointerType === 'touch') return;
    stage.scrollLeft = start.left + start.x - event.clientX;
    stage.scrollTop = start.top + start.y - event.clientY;
  });
  stage.addEventListener('pointercancel', () => { start = null; });
  stage.addEventListener('pointerup', event => {
    if (!start) return;
    const dx = event.clientX - start.x;
    const dy = event.clientY - start.y;
    start = null;
    if (Math.hypot(dx, dy) < 8) setZoom(!magnified(), event);
    else if (!magnified() && Math.abs(dx) > Math.max(44, Math.abs(dy) * 1.5)) step(dx < 0 ? 1 : -1);
  });
})();
