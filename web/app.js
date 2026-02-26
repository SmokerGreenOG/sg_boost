const wrap = document.getElementById('wrap');
const pointsEl = document.getElementById('points');
const statusEl = document.getElementById('status');
const closeBtn = document.getElementById('close');

function openUi() {
  wrap.classList.remove('hidden');
}
function closeUi() {
  wrap.classList.add('hidden');
  fetch(`https://${GetParentResourceName()}/close`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json; charset=UTF-8' },
    body: JSON.stringify({})
  });
}

window.addEventListener('message', (event) => {
  const data = event.data || {};
  if (data.action === 'open') openUi();
  if (data.action === 'close') wrap.classList.add('hidden');

  if (data.action === 'points') {
    pointsEl.textContent = String(data.points ?? 0);
  }
  if (data.action === 'status') {
    statusEl.textContent = String(data.status ?? '');
  }
});

closeBtn.addEventListener('click', closeUi);
document.addEventListener('keydown', (e) => {
  if (e.key === 'Escape') closeUi();
});
