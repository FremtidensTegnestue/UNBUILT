'use strict';

const studies = Array.from(document.querySelectorAll('.study'));
const viewer = document.getElementById('viewer');
const pane = viewer.querySelector('.viewer-pane');
const image = viewer.querySelector('.viewer-image');
const zoom = document.getElementById('zoom');
let current = -1;
let opener;

function resetZoom() {
  viewer.classList.remove('enlarged');
  zoom.setAttribute('aria-pressed', 'false');
  zoom.textContent = 'Originalstørrelse';
  pane.scrollTo(0, 0);
}

function showSelection() {
  current = studies.findIndex(study => '#vis-' + study.id === location.hash);
  if (current < 0) {
    if (viewer.open) {
      viewer.close();
      opener?.focus({preventScroll: true});
    }
    return;
  }
  const study = studies[current];
  document.getElementById('viewer-title').textContent = study.querySelector('h3').textContent;
  image.replaceChildren(study.querySelector('.screen').cloneNode(true));
  resetZoom();
  if (!viewer.open) viewer.showModal();
}

function step(offset) {
  const pos = (current + offset + studies.length) % studies.length;
  history.replaceState(history.state, '', '#vis-' + studies[pos].id);
  showSelection();
}

function closeViewer() {
  if (history.state?.fromGallery) {
    history.back();
  } else {
    history.replaceState(null, '', '#' + studies[current].id);
    showSelection();
  }
}

for (const study of studies) {
  const link = study.querySelector('[data-preview]');
  link.addEventListener('click', event => {
    if (event.ctrlKey || event.metaKey || event.shiftKey || event.altKey) return;
    event.preventDefault();
    opener = link;
    history.pushState({fromGallery: true}, '', '#vis-' + study.id);
    showSelection();
  });
}
document.getElementById('close').addEventListener('click', closeViewer);
document.getElementById('prev').addEventListener('click', () => step(-1));
document.getElementById('next').addEventListener('click', () => step(1));
zoom.addEventListener('click', () => {
  const enlarged = viewer.classList.toggle('enlarged');
  zoom.textContent = enlarged ? 'Tilpas til vindue' : 'Originalstørrelse';
  zoom.setAttribute('aria-pressed', enlarged ? 'true' : 'false');
  pane.scrollTo(0, 0);
});
viewer.addEventListener('cancel', event => { event.preventDefault(); closeViewer(); });
viewer.addEventListener('keydown', event => {
  if (event.key === 'ArrowRight') step(1);
  if (event.key === 'ArrowLeft') step(-1);
});
window.addEventListener('popstate', showSelection);
showSelection();
