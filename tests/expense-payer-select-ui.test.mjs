import assert from 'node:assert/strict';
import test, { after, before } from 'node:test';
import React from 'react';
import { renderToStaticMarkup } from 'react-dom/server';
import { createServer } from 'vite';

const projectRoot = new URL('..', import.meta.url).pathname;
let viteServer;
let ExpenseSplitFields;
let ExpenseComparison;
let ExpensePayerSelect;
let ExpensePayerSelectMenu;

before(async () => {
  viteServer = await createServer({
    appType: 'custom',
    configFile: false,
    logLevel: 'silent',
    root: projectRoot,
    server: { middlewareMode: true }
  });
  ({ ExpenseSplitFields, ExpensePayerSelect, ExpensePayerSelectMenu } = await viteServer.ssrLoadModule('/src/App.jsx'));
  ({ ExpenseComparison } = await viteServer.ssrLoadModule('/src/ExpenseComparison.jsx'));
});

after(async () => {
  await viteServer?.close();
});

test('renders the selected payer as an accessible themed combobox trigger', () => {
  assert.equal(typeof ExpensePayerSelect, 'function', 'the payer field exposes a custom combobox');
  const markup = renderToStaticMarkup(React.createElement(ExpensePayerSelect, {
    id: 'test-payer',
    labelId: 'test-payer-label',
    ariaLabel: '지출자',
    options: [{ id: 'self', name: '나' }, { id: 'jisu', name: '지수' }],
    value: 'jisu',
    onChange() {}
  }));

  assert.match(markup, /role="combobox"/);
  assert.match(markup, /aria-expanded="false"/);
  assert.match(markup, /aria-labelledby="test-payer-label test-payer-value"/);
  assert.match(markup, /지수/);
  assert.doesNotMatch(markup, /<select/);
});

test('renders selectable listbox options and emits the chosen participant id', () => {
  assert.equal(typeof ExpensePayerSelectMenu, 'function', 'the combobox uses a real accessible option list');
  let selectedId = null;
  const menu = ExpensePayerSelectMenu({
    id: 'test-payer',
    labelId: 'test-payer-label',
    ariaLabel: '지출자',
    options: [{ id: 'self', name: '나' }, { id: 'jisu', name: '지수' }],
    selectedId: 'self',
    activeIndex: 1,
    onSelect: id => { selectedId = id; },
    onActiveIndexChange() {},
    optionRefs: { current: [] }
  });
  const markup = renderToStaticMarkup(menu);
  const optionElements = React.Children.toArray(menu.props.children);

  assert.match(markup, /role="listbox"/);
  assert.match(markup, /role="option" aria-selected="true"/);
  assert.equal(optionElements[1].props.role, 'option');
  optionElements[1].props.onClick();
  assert.equal(selectedId, 'jisu');
});

test('the split editor can remove the payer and keeps the last beneficiary selected', () => {
  const participants = [{ id: 'friend', name: '친구' }];
  let draft = { payerId: 'self', participantIds: ['self', 'friend'] };
  const render = () => ExpenseSplitFields({ participants, ...draft, onChange: patch => { draft = { ...draft, ...patch }; } });
  const buttons = () => render().props.children[1].props.children[1].props.children;
  buttons()[0].props.onClick();
  assert.equal(draft.participantIdsExplicit, true);
  assert.deepEqual(draft.participantIds, ['friend']);
  assert.equal(buttons()[1].props.disabled, true);
  render().props.children[0].props.children[1].props.onChange('self');
  assert.deepEqual(draft.participantIds, ['friend']);
});

test('comparison renders daily, category, payment and per-person results from stored expenses', () => {
  const trips = [
    { id: 'a', name: 'A', startDate: '2026-03-01', endDate: '2026-03-02', settlementParticipants: [{ id: 'friend', name: '친구' }],
      expenses: [{ amount: 100, day: 0 }, { amount: 202, day: 2, paymentMethod: 'cash' }] },
    { id: 'b', name: 'B', expenses: [{ amount: 1, currency: 'USD' }] }
  ];
  const markup = renderToStaticMarkup(React.createElement(ExpenseComparison, { trips, activeTripId: 'a' }));
  for (const label of ['1인당', '하루 1인당', '일차별 지출', '카테고리별 지출', '결제 수단별 지출']) assert.ok(markup.includes(label));
  assert.match(markup, /하루 1인당<\/th><td>₩51<\/td><td>—/);
  assert.match(markup, /1인당<\/th><td>₩151/);
});
