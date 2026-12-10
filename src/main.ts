import * as THREE from 'three';
import {
  confirmSelection,
  giveTurnToPlayer,
  newGame,
  nextRound,
  resolveRound,
  selectGlass,
  startGame,
  type GameState,
} from './game';
import './style.css';

const SAVE_KEY = 'pukey-prototype-save';
const app = document.querySelector<HTMLDivElement>('#app')!;

function isGameState(value: unknown): value is GameState {
  if (!value || typeof value !== 'object') return false;
  const candidate = value as Partial<GameState>;
  const phases = ['intro', 'choose', 'reveal', 'result', 'gameOver'];
  const winners = ['player', 'goddess', 'draw', null];
  return phases.includes(String(candidate.phase))
    && Number.isFinite(candidate.playerAlcohol) && Number(candidate.playerAlcohol) >= 0
    && Number.isFinite(candidate.goddessAlcohol) && Number(candidate.goddessAlcohol) >= 0
    && Number.isFinite(candidate.playerLimit) && Number(candidate.playerLimit) > 0
    && Number.isFinite(candidate.goddessLimit) && Number(candidate.goddessLimit) > 0
    && Number.isInteger(candidate.round) && Number(candidate.round) > 0
    && (candidate.currentTurn === 'player' || candidate.currentTurn === 'goddess')
    && (candidate.roundStarter === 'player' || candidate.roundStarter === 'goddess')
    && (candidate.selectedGlass === null || Number.isInteger(candidate.selectedGlass))
    && (candidate.goddessGlass === null || Number.isInteger(candidate.goddessGlass))
    && Array.isArray(candidate.glasses) && candidate.glasses.length >= 2
    && candidate.glasses.every((glass) => glass
      && Number.isInteger(glass.id)
      && typeof glass.name === 'string'
      && Number.isFinite(glass.alcohol) && glass.alcohol >= 0
      && typeof glass.sourceAsset === 'string')
    && (candidate.goddessGlass === null || candidate.glasses.some((glass) => glass.id === candidate.goddessGlass))
    && typeof candidate.lastMessage === 'string'
    && winners.includes(candidate.winner as string | null);
}

function loadGame(): GameState {
  try {
    const saved = localStorage.getItem(SAVE_KEY);
    if (!saved) return newGame();
    const parsed: unknown = JSON.parse(saved);
    if (isGameState(parsed)) return parsed;
  } catch {
    // Storage can be disabled or contain stale/corrupt state; start a clean session.
  }
  try { localStorage.removeItem(SAVE_KEY); } catch { /* Ignore storage restrictions. */ }
  return newGame();
}

let state = loadGame();
let helpOpen = false;

const backdrop = document.createElement('canvas');
backdrop.className = 'bar-canvas';
backdrop.setAttribute('aria-hidden', 'true');
app.append(backdrop);

const scene = new THREE.Scene();
scene.background = new THREE.Color('#100d12');
const camera = new THREE.PerspectiveCamera(45, 1, 0.1, 100);
camera.position.set(0, 2.5, 8);
scene.add(new THREE.HemisphereLight(0xffd6ad, 0x17101d, 2.3));
const light = new THREE.PointLight(0xff9d54, 28, 20);
light.position.set(1, 4, 2);
scene.add(light);
const counter = new THREE.Mesh(
  new THREE.BoxGeometry(14, 0.35, 4),
  new THREE.MeshStandardMaterial({ color: '#40251f', roughness: 0.65 }),
);
counter.position.set(0, -0.3, 0);
scene.add(counter);
for (let index = 0; index < 5; index += 1) {
  const orb = new THREE.Mesh(
    new THREE.SphereGeometry(0.13, 16, 12),
    new THREE.MeshStandardMaterial({
      color: index % 2 ? '#e1ad67' : '#a74c66',
      emissive: index % 2 ? '#4a2b12' : '#421725',
    }),
  );
  orb.position.set(-3.3 + index * 1.65, 0.2, -1.1);
  scene.add(orb);
}

let renderer: THREE.WebGLRenderer | null = null;
try {
  renderer = new THREE.WebGLRenderer({ canvas: backdrop, alpha: false, antialias: true });
  renderer.setPixelRatio(Math.min(window.devicePixelRatio || 1, 1.5));
} catch {
  backdrop.hidden = true;
}

function resizeScene() {
  if (!renderer) return;
  const width = Math.max(app.clientWidth, 1);
  const height = Math.max(app.clientHeight, 1);
  renderer.setSize(width, height, false);
  camera.aspect = width / height;
  camera.updateProjectionMatrix();
  renderer.render(scene, camera);
}

if (typeof ResizeObserver !== 'undefined') {
  new ResizeObserver(resizeScene).observe(app);
} else {
  window.addEventListener('resize', resizeScene, { passive: true });
}
resizeScene();

function escapeHTML(text: string): string {
  return text.replace(/[&<>"']/g, (character) => ({
    '&': '&amp;',
    '<': '&lt;',
    '>': '&gt;',
    '"': '&quot;',
    "'": '&#39;',
  })[character]!);
}

function meter(label: string, value: number, limit: number, tone: 'rose' | 'gold'): string {
  const progress = Math.max(0, Math.min(100, (value / limit) * 100));
  return `
    <div class="meter ${tone}" role="group" aria-label="${label} ${value}，上限 ${limit}">
      <div class="meter-line">
        <span>${label}</span>
        <strong>${value}<small> / ${limit}</small></strong>
      </div>
      <div class="meter-track" role="progressbar" aria-label="${label}" aria-valuemin="0" aria-valuemax="${limit}" aria-valuenow="${value}">
        <i style="width:${progress}%"></i>
      </div>
    </div>`;
}

function currentAction(): string {
  if (state.phase === 'intro') return '<button class="primary" data-action="start">开始对局 <span aria-hidden="true">→</span></button>';
  if (state.phase === 'choose' && state.currentTurn === 'goddess') {
    return '<button class="primary" data-action="auto">女神已落杯，开始你的选择 <span aria-hidden="true">✦</span></button>';
  }
  if (state.phase === 'choose') {
    return `<button class="primary" data-action="confirm" ${state.selectedGlass === null ? 'disabled' : ''}>确认并揭晓 <span aria-hidden="true">→</span></button>`;
  }
  if (state.phase === 'reveal') return '<button class="primary" data-action="resolve">揭晓酒杯 <span aria-hidden="true">→</span></button>';
  if (state.phase === 'result') return '<button class="primary" data-action="next">继续下一轮 <span aria-hidden="true">→</span></button>';
  return '<button class="primary" data-action="restart">再来一局 <span aria-hidden="true">↻</span></button>';
}

function statusText(): string {
  if (state.phase === 'intro') return '准备好开始这场离线牌桌对决了吗？';
  if (state.phase === 'choose' && state.currentTurn === 'goddess') return '女神先手已落杯。她选中的酒杯不能再选。';
  if (state.phase === 'choose' && state.selectedGlass === null) return '请先挑选一杯。当前酒杯数值仅用于原型测试。';
  return state.lastMessage;
}

function render(focusSelector?: string) {
  try { localStorage.setItem(SAVE_KEY, JSON.stringify(state)); } catch { /* Game remains playable without persistence. */ }

  const drinks = state.glasses.map((drink) => {
    const selected = state.selectedGlass === drink.id;
    const opponentSelected = state.goddessGlass === drink.id;
    const disabled = state.phase !== 'choose' || state.currentTurn !== 'player' || opponentSelected;
    const icon = drink.trick === 'safe' ? '✦' : drink.trick === 'strong' ? '♨' : drink.trick === 'reverse' ? '☾' : '◉';
    const level = drink.alcohol === 0 ? '无酒精' : `烈度 ${'●'.repeat(Math.min(5, drink.alcohol))}`;
    const ariaLabel = `${escapeHTML(drink.name)}，${level}${opponentSelected ? '，女神已选' : ''}，${escapeHTML(drink.sourceAsset)}`;
    return `
      <button type="button" class="glass ${selected ? 'selected' : ''} ${opponentSelected ? 'opponent-selected' : ''}" data-glass="${drink.id}"
        aria-pressed="${selected}" aria-label="${ariaLabel}"
        title="${escapeHTML(drink.sourceAsset)}" ${disabled ? 'disabled' : ''}>
        <span class="glass-icon" aria-hidden="true">${icon}</span>
        <span class="glass-name">${escapeHTML(drink.name)}</span>
        <span class="glass-strength">${level}</span>
        ${opponentSelected ? '<span class="glass-lock">女神已选</span>' : ''}
      </button>`;
  }).join('');

  const winnerMessage = state.winner === 'draw'
    ? '本局平手'
    : state.winner === 'player'
      ? '你赢了'
      : state.winner === 'goddess'
        ? '女神赢了'
        : '';
  const helpPanel = helpOpen ? `
    <aside class="help-panel" aria-labelledby="help-title">
      <div class="help-head"><h3 id="help-title">原型玩法</h3><button type="button" data-action="close-help" aria-label="关闭玩法说明">×</button></div>
      <p>掷硬币决定先手。轮到你时选一杯并揭晓；醉意超过上限的一方落败。</p>
      <p class="help-note">当前酒杯、烈度和胜负规则均为可玩性占位，尚未从原作数据验证。</p>
    </aside>` : '';

  app.querySelector('.screen')?.remove();
  const screen = document.createElement('main');
  screen.className = 'screen';
  screen.innerHTML = `
    <header>
      <div class="brand"><span class="brand-mark" aria-hidden="true">✦</span><span>AFTER HOURS <b>酒吧对决</b></span></div>
      <button type="button" class="icon-btn" aria-label="开始新局" title="开始新局" data-action="restart">↻</button>
    </header>
    <section class="hero" aria-labelledby="game-title">
      <div class="eyebrow">ROUND ${String(state.round).padStart(2, '0')} <i></i> DRINK OR BE DRUNK</div>
      <h1 id="game-title">今夜，<em>谁先醉？</em></h1>
      <p class="subtitle">挑一杯你敢喝的。女神也会选一杯。</p>
    </section>
    <section class="duel" aria-label="对局醉意状态">
      <article class="portrait goddess">
        <div class="portrait-art"><div class="halo"></div><div class="silhouette" aria-hidden="true">♀</div><span class="portrait-tag">THE GODDESS</span></div>
        <div class="player-name">酒吧女神 <span>对手</span></div>
        ${meter('醉意', state.goddessAlcohol, state.goddessLimit, 'rose')}
      </article>
      <div class="versus" aria-hidden="true"><span>VS</span><i></i></div>
      <article class="portrait you">
        <div class="portrait-art"><div class="halo"></div><div class="silhouette" aria-hidden="true">你</div><span class="portrait-tag">PLAYER ONE</span></div>
        <div class="player-name">你 <span>玩家</span></div>
        ${meter('醉意', state.playerAlcohol, state.playerLimit, 'gold')}
      </article>
    </section>
    <section class="table-area" aria-labelledby="table-title">
      <div class="section-head">
        <div><span class="kicker">YOUR MOVE</span><h2 id="table-title">挑选一杯</h2></div>
        <span class="count">${state.glasses.length} 杯待选</span>
      </div>
      <div class="glasses">${drinks}</div>
      <div class="message" role="status" aria-live="polite"><span class="message-dot" aria-hidden="true"></span><span>${escapeHTML(statusText())}</span></div>
      ${winnerMessage ? `<div class="winner-banner" role="status">${winnerMessage}</div>` : ''}
      ${currentAction()}
      ${helpPanel}
    </section>
    <footer><span>离线原型 · 规则暂定</span><button type="button" data-action="help" aria-expanded="${helpOpen}">玩法说明</button></footer>`;
  app.append(screen);
  if (focusSelector) screen.querySelector<HTMLElement>(focusSelector)?.focus({ preventScroll: true });
}

app.addEventListener('click', (event) => {
  const origin = event.target instanceof Element ? event.target : null;
  const target = origin?.closest<HTMLElement>('[data-action], [data-glass]');
  if (!target) return;

  let focusSelector: string | undefined;
  if (target.dataset.glass !== undefined) {
    const id = Number(target.dataset.glass);
    state = selectGlass(state, id);
    focusSelector = `[data-glass="${id}"]`;
  } else {
    switch (target.dataset.action) {
      case 'start':
        state = startGame(state, Math.random() < 0.5 ? 1 : 2);
        focusSelector = '.primary';
        break;
      case 'confirm':
        state = confirmSelection(state);
        focusSelector = '.primary';
        break;
      case 'resolve':
        state = resolveRound(state);
        focusSelector = '.primary';
        break;
      case 'next':
        state = nextRound(state);
        focusSelector = '.primary';
        break;
      case 'restart':
        state = newGame();
        helpOpen = false;
        focusSelector = '.primary';
        break;
      case 'auto':
        state = giveTurnToPlayer(state);
        focusSelector = '.glass:not(:disabled)';
        break;
      case 'help':
        helpOpen = !helpOpen;
        focusSelector = helpOpen ? '.help-panel button' : '[data-action="help"]';
        break;
      case 'close-help':
        helpOpen = false;
        focusSelector = '[data-action="help"]';
        break;
      default:
        return;
    }
  }
  render(focusSelector);
});

render();
