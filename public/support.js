const byId = id => document.getElementById(id);
const createForm = byId('create-form');
const readForm = byId('read-form');
const category = byId('category');
const message = byId('message');
const consent = byId('consent');
const code = byId('code');
const codePattern = /^[A-Za-z0-9_-]{24}$/;
const dateFormat = new Intl.DateTimeFormat('ko-KR', {
  dateStyle: 'medium', timeStyle: 'short', timeZone: 'Asia/Seoul'
});

let currentCode = '';
let pending = null;

function clearFeedback() {
  byId('status').textContent = '';
  byId('error').textContent = '';
  document.querySelectorAll('[aria-invalid]').forEach(field => field.removeAttribute('aria-invalid'));
}

function showError(reason, field) {
  byId('status').textContent = '';
  const error = byId('error');
  const target = field?.closest('.select, .agreement') || field || byId('reply');
  target.after(error);
  error.textContent = reason;
  if (field) {
    field.setAttribute('aria-invalid', 'true');
    field.focus();
  }
  error.scrollIntoView({ block: 'nearest' });
}

function countMessage() {
  const length = Array.from(message.value.trim()).length;
  byId('count').textContent = length.toLocaleString('ko-KR') + ' / 1,500';
  byId('count').classList.toggle('over', length > 1500);
}

function showDate(id, timestamp) {
  const date = new Date(timestamp);
  if (!timestamp || Number.isNaN(date.getTime())) throw new Error('기한을 확인할 수 없어요.');
  byId(id).dateTime = date.toISOString();
  byId(id).textContent = dateFormat.format(date) + ' (한국 시간)';
}

function setBusy(action) {
  const writing = action === 'create' || action === 'delete';
  byId('tab-create').disabled = writing;
  byId('tab-reply').disabled = writing;
  createForm.querySelector('fieldset').disabled = Boolean(action);
  readForm.querySelector('fieldset').disabled = Boolean(action);
  byId('confirm-delete').disabled = writing;
  byId('cancel-delete').disabled = writing;
}

function confirmDeletion(show) {
  byId('confirm').hidden = !show;
  byId('result-actions').hidden = show;
}

// Never keep a code or a message across views, including back-forward cache restores.
function reset(reply) {
  pending?.abort();
  pending = null;
  currentCode = '';
  clearFeedback();
  createForm.reset();
  readForm.reset();
  countMessage();
  setBusy(null);
  for (const id of ['receipt-code', 'result-message', 'result-reply', 'result-title', 'result-category']) {
    byId(id).textContent = '';
  }
  for (const id of ['receipt-expiry', 'created-at', 'result-expiry']) {
    byId(id).textContent = '';
    byId(id).removeAttribute('datetime');
  }
  confirmDeletion(false);
  byId('receipt').hidden = true;
  byId('result').hidden = true;
  createForm.hidden = false;
  readForm.hidden = false;
  byId('compose').hidden = reply;
  byId('reply').hidden = !reply;
  byId('tab-create').setAttribute('aria-pressed', String(!reply));
  byId('tab-reply').setAttribute('aria-pressed', String(reply));
}

function showReceipt(data) {
  if (typeof data?.code !== 'string' || !codePattern.test(data.code)) throw new Error('확인 코드를 받지 못했어요.');
  showDate('receipt-expiry', data.expiresAt);
  createForm.reset();
  createForm.hidden = true;
  byId('receipt-code').textContent = data.code;
  byId('receipt').hidden = false;
  byId('receipt-title').focus();
}

function showReply(data, requestedCode) {
  const type = Array.from(category.options).find(item => item.value && item.value === data?.category);
  if (!type || typeof data.message !== 'string' || !(data.reply === null || typeof data.reply === 'string')) {
    throw new Error('문의 내용을 확인할 수 없어요.');
  }
  showDate('created-at', data.createdAt);
  showDate('result-expiry', data.expiresAt);
  currentCode = requestedCode;
  readForm.reset();
  readForm.hidden = true;
  byId('result-title').textContent = data.reply ? '답변이 도착했어요' : '답변을 기다리고 있어요';
  byId('result-reply').textContent = data.reply || '운영자가 답변을 작성하면 여기에 표시됩니다.';
  byId('result-category').textContent = type.textContent;
  byId('result-message').textContent = data.message;
  byId('result').hidden = false;
  byId('result-title').focus();
}

const progress = { create: '문의를 보내고 있어요…', read: '답변을 조회하고 있어요…', delete: '문의를 삭제하고 있어요…' };
const fallback = {
  404: '문의를 찾을 수 없어요. 확인 코드와 보관 기간을 확인해 주세요.',
  429: '요청이 많아요. 잠시 후 다시 시도해 주세요.',
  503: '지금은 문의 서비스를 이용할 수 없어요. 잠시 후 다시 시도해 주세요.'
};

async function send(payload) {
  if (pending) return;
  clearFeedback();
  const controller = new AbortController();
  pending = controller;
  const { action } = payload;
  setBusy(action);
  byId('status').textContent = progress[action];
  const timeout = setTimeout(() => controller.abort(), 20000);
  try {
    const response = await fetch('/api/support', {
      method: 'POST', credentials: 'omit', cache: 'no-store', redirect: 'error',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify(payload), signal: controller.signal
    });
    const data = await response.json().catch(() => null);
    if (pending !== controller) return;
    byId('status').textContent = '';
    if (!response.ok) {
      const reason = data?.error?.message;
      showError(typeof reason === 'string' && reason || fallback[response.status] || '요청을 처리하지 못했어요. 잠시 후 다시 시도해 주세요.');
      return;
    }
    if (action === 'create') showReceipt(data);
    if (action === 'read') showReply(data, payload.code);
    if (action === 'delete') {
      if (data?.deleted !== true) throw new Error('삭제 결과를 확인할 수 없어요.');
      reset(true);
      byId('status').textContent = '문의를 삭제했어요.';
      byId('lookup').focus();
    }
  } catch {
    if (pending === controller) showError('처리 결과를 확인할 수 없어요. 연결 상태를 확인한 뒤 다시 시도해 주세요.');
  } finally {
    clearTimeout(timeout);
    if (pending === controller) {
      pending = null;
      setBusy(null);
    }
  }
}

createForm.addEventListener('submit', event => {
  event.preventDefault();
  clearFeedback();
  const value = message.value.trim();
  const length = Array.from(value).length;
  if (!category.value) return showError('문의 유형을 선택해 주세요.', category);
  if (length < 5 || length > 1500) return showError('문의 내용은 5자 이상 1,500자 이하로 적어 주세요.', message);
  if (!consent.checked) return showError('문의 정보 보관에 동의해 주세요.', consent);
  send({ action: 'create', category: category.value, message: value, consent: true });
});

readForm.addEventListener('submit', event => {
  event.preventDefault();
  clearFeedback();
  const value = code.value.trim();
  if (!codePattern.test(value)) return showError('24자리 확인 코드를 정확히 입력해 주세요.', code);
  send({ action: 'read', code: value });
});

message.addEventListener('input', countMessage);
for (const form of [createForm, readForm]) form.addEventListener('input', clearFeedback);
byId('copy-code').addEventListener('click', async () => {
  const value = byId('receipt-code').textContent;
  if (!value) return;
  try {
    await navigator.clipboard.writeText(value);
    if (byId('receipt-code').textContent === value) byId('status').textContent = '확인 코드를 복사했어요.';
  } catch {
    if (byId('receipt-code').textContent !== value) return;
    window.getSelection()?.selectAllChildren(byId('receipt-code'));
    byId('status').textContent = '자동 복사가 되지 않아요. 위 코드를 선택해 직접 복사해 주세요.';
  }
});
byId('clear-receipt').addEventListener('click', () => {
  reset(false);
  byId('tab-create').focus();
});
byId('close-result').addEventListener('click', () => {
  reset(true);
  byId('tab-reply').focus();
});
byId('delete-request').addEventListener('click', () => {
  confirmDeletion(true);
  byId('cancel-delete').focus();
});
byId('cancel-delete').addEventListener('click', () => {
  clearFeedback();
  confirmDeletion(false);
  byId('delete-request').focus();
});
byId('confirm-delete').addEventListener('click', () => {
  if (currentCode && !byId('confirm').hidden) send({ action: 'delete', code: currentCode });
});

function changeView(reply) {
  if (byId('reply').hidden === !reply) return;
  reset(reply);
  history.replaceState(null, '', location.pathname + (reply ? '#reply' : ''));
}
byId('tab-create').addEventListener('click', () => changeView(false));
byId('tab-reply').addEventListener('click', () => changeView(true));
window.addEventListener('hashchange', () => changeView(location.hash === '#reply'));
window.addEventListener('pagehide', () => reset(false));
window.addEventListener('pageshow', event => {
  if (event.persisted) reset(location.hash === '#reply');
});
reset(location.hash === '#reply');
