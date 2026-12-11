import * as THREE from 'three';
import {
  buySoul,
  confirmSelection,
  giveTurnToPlayer,
  leaveShopToNextStage,
  newGame,
  nextRound,
  resolveRound,
  selectGlass,
  startGame,
  usePlayerSkill,
  type Difficulty,
  type GameState,
} from './game';
import { allLevels, endingThumbnails, playerSkillByAsset, soulByAsset } from './gameData';
import mediaManifest from './generated/mediaManifest.json';
import { audio } from './audio';
import './style.css';

const SAVE_KEY = 'pukey-goddess-save-v2';
const app = document.querySelector<HTMLDivElement>('#app')!;

function loadGame(): GameState {
  try {
    const raw = localStorage.getItem(SAVE_KEY);
    if (!raw) return newGame();
    const parsed = JSON.parse(raw) as Partial<GameState>;
    if (
      parsed
      && typeof parsed.phase === 'string'
      && typeof parsed.playerLimit === 'number'
      && Array.isArray(parsed.glasses)
      && parsed.glasses.length > 0
      && Array.isArray(parsed.playerHandSkills)
    ) {
      return parsed as GameState;
    }
  } catch {
    // Ignore corrupt local state
  }
  return newGame();
}

let state = loadGame();
let drawer: 'none' | 'help' | 'endings' = 'none';
let activeSpeech = '';
let animFrameIndex = 0;

type AnimKey = keyof typeof mediaManifest.animations;
function currentAnimKey(): AnimKey {
  if (state.phase === 'shop' || state.phase === 'victory' || state.goddessAlcohol / Math.max(1, state.goddessLimit) >= 0.75) {
    return 'puke';
  }
  if (state.phase === 'gameOver' && state.winner === 'goddess') return 'win';
  if (state.lastFamSkill) return 'trick';
  return 'cheers';
}

function triggerVoiceLine(mode: 'battle' | 'bar') {
  const pool = mode === 'bar'
    ? mediaManifest.barVoices.filter((v) => v.text)
    : mediaManifest.battleVoices.filter((v) => v.text);
  if (pool.length === 0) return;
  const picked = pool[Math.floor(Math.random() * pool.length)];
  activeSpeech = picked.text;
  audio.playVoice(picked.id);
}

window.setInterval(() => {
  const img = app.querySelector<HTMLImageElement>('.fam-portrait-img');
  if (!img) return;
  const frames = mediaManifest.animations[currentAnimKey()];
  if (!frames || frames.length === 0) return;
  animFrameIndex = (animFrameIndex + 1) % frames.length;
  img.src = frames[animFrameIndex];
}, 150);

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
  return text.replace(/[&<>"']/g, (ch) => ({
    '&': '&amp;',
    '<': '&lt;',
    '>': '&gt;',
    '"': '&quot;',
    "'": '&#39;',
  })[ch]!);
}

function meter(label: string, value: number, limit: number, tone: 'rose' | 'gold'): string {
  const progress = Math.max(0, Math.min(100, (value / Math.max(1, limit)) * 100));
  return `
    <div class="meter ${tone}" role="group" aria-label="${label} ${value}，上限 ${limit}">
      <div class="meter-line">
        <span>${label}</span>
        <strong>${value}<small> / ${limit}</small></strong>
      </div>
      <div class="meter-track" role="progressbar" aria-valuemin="0" aria-valuemax="${limit}" aria-valuenow="${value}">
        <i style="width:${progress}%"></i>
      </div>
    </div>`;
}

function renderGlasses(): string {
  return state.glasses.map((glass) => {
    const selected = state.selectedGlass === glass.id;
    const opponentSelected = state.goddessGlass === glass.id && state.phase !== 'result';
    const disabled = state.phase !== 'choose' || state.currentTurn !== 'player' || opponentSelected;
    const showDetails = glass.revealed || state.phase === 'result' || state.phase === 'gameOver' || state.phase === 'victory';
    const iconHtml = showDetails && glass.icon
      ? `<img class="glass-img" src="./media/bottles/${escapeHTML(glass.icon)}.png" alt="" onerror="this.hidden=true" />`
      : '';
    const alcLabel = !showDetails
      ? '未知酒杯'
      : glass.alcohol < 0
        ? `醒酒 ${glass.alcohol}`
        : `酒精度 +${glass.alcohol}`;
    return `
      <button type="button" class="glass ${selected ? 'selected' : ''} ${opponentSelected ? 'opponent-selected' : ''} ${glass.multiplied ? 'multiplied' : ''}"
        data-glass="${glass.id}" aria-pressed="${selected}" ${disabled ? 'disabled' : ''}>
        ${iconHtml}
        <span class="glass-icon" aria-hidden="true">${showDetails ? (glass.alcohol < 0 ? '💧' : glass.alcohol >= 4 ? '🔥' : '🍷') : '🍸'}</span>
        <span class="glass-name">${showDetails ? escapeHTML(glass.name) : `酒杯 #${glass.id + 1}`}</span>
        <span class="glass-strength">${alcLabel}${glass.multiplied ? ' ×2' : ''}</span>
        ${opponentSelected ? '<span class="glass-lock">女神已选</span>' : ''}
      </button>`;
  }).join('');
}

function renderSkills(): string {
  if (state.phase === 'intro' || state.phase === 'shop') return '';
  const disabled = state.phase !== 'choose' || state.currentTurn !== 'player';
  if (state.playerHandSkills.length === 0) {
    return '<div class="skills-empty">手牌暂无技能，喝下酒杯可抽取新技能</div>';
  }
  const items = state.playerHandSkills.map((asset) => {
    const def = playerSkillByAsset.get(asset);
    const name = def?.name ?? asset;
    const imgHtml = def?.icon
      ? `<img class="skill-img" src="./media/cards/${escapeHTML(def.icon)}.png" alt="" onerror="this.hidden=true" />`
      : '';
    return `
      <button type="button" class="skill-chip" data-skill="${escapeHTML(asset)}" ${disabled ? 'disabled' : ''} title="${escapeHTML(def?.description || name)}">
        ${imgHtml}
        <span>${escapeHTML(name)}</span>
      </button>`;
  }).join('');
  return `<div class="skills-bar" aria-label="技能手牌">${items}</div>`;
}

function renderShop(): string {
  if (state.phase !== 'shop') return '';
  const cards = state.shopOffers.map((asset) => {
    const soul = soulByAsset.get(asset);
    if (!soul) return '';
    const canAfford = state.coins >= soul.requiredCoin;
    return `
      <button type="button" class="shop-card" data-buy-soul="${escapeHTML(asset)}" ${canAfford ? '' : 'disabled'}>
        <div class="shop-head"><strong>${escapeHTML(soul.name)}</strong><span>🪙 ${soul.requiredCoin}</span></div>
        <p>${escapeHTML(soul.descriptionSub || soul.descriptionMain || '契约灵魂以获得永久加成')}</p>
      </button>`;
  }).join('');
  return `
    <section class="shop-area" aria-label="灵魂酒吧补给">
      <div class="section-head">
        <div><span class="kicker">SOUL BAR</span><h2>灵魂酒吧 · 🪙 ${state.coins}</h2></div>
        <span class="count">已契约 ${state.ownedSouls.length}</span>
      </div>
      <div class="shop-grid">${cards || '<p class="skills-empty">本轮灵魂已全部契约</p>'}</div>
      <button type="button" class="primary" data-action="leave-shop">前往下一轮 <span aria-hidden="true">→</span></button>
    </section>`;
}

function renderDrawer(): string {
  if (drawer === 'help') {
    return `
      <aside class="help-panel" aria-labelledby="help-title">
        <div class="help-head"><h3 id="help-title">正式规则说明</h3><button type="button" data-action="close-drawer" aria-label="关闭">×</button></div>
        <p>采用游戏本体解析出的真实规则：玩家初始酒量上限 14，共 5 个正式关卡；每轮桌面按官方权重发出 3 杯酒（含解酒水等转化规则）。</p>
        <p class="help-note">轮到你时可先发动技能（查杯、酒精度翻倍、提升上限等），再选杯揭晓；击败女神后进入灵魂酒吧消耗硬币解锁新酒杯与加成。</p>
      </aside>`;
  }
  if (drawer === 'endings') {
    const items = endingThumbnails.map((e) => {
      const unlocked = state.unlockedEndings.includes(e.id);
      return `
        <div class="ending-item ${unlocked ? 'unlocked' : ''}">
          ${unlocked ? `<img src="./media/endings/${e.id}.png" alt="" onerror="this.hidden=true" />` : '<span class="ending-lock">🔒</span>'}
          <span>${unlocked ? escapeHTML(e.title) : '未解锁结局'}</span>
        </div>`;
    }).join('');
    return `
      <aside class="help-panel" aria-labelledby="endings-title">
        <div class="help-head"><h3 id="endings-title">结局画廊 (${state.unlockedEndings.length}/${endingThumbnails.length})</h3><button type="button" data-action="close-drawer" aria-label="关闭">×</button></div>
        <div class="endings-grid">${items}</div>
      </aside>`;
  }
  return '';
}

function currentAction(): string {
  if (state.phase === 'intro') {
    return `
      <div class="difficulty-row">
        <button type="button" class="mode-btn ${state.difficulty === 'normal' ? 'active' : ''}" data-difficulty="normal">普通模式</button>
        <button type="button" class="mode-btn ${state.difficulty === 'hard' ? 'active' : ''}" data-difficulty="hard">困难模式 (×1.5)</button>
      </div>
      <button type="button" class="primary" data-action="start">掷硬币开始对局 <span aria-hidden="true">→</span></button>`;
  }
  if (state.phase === 'shop') return '';
  if (state.phase === 'choose' && state.currentTurn === 'goddess') {
    return '<button type="button" class="primary" data-action="auto">女神已落杯，开始你的选择 <span aria-hidden="true">✦</span></button>';
  }
  if (state.phase === 'choose') {
    return `<button type="button" class="primary" data-action="confirm" ${state.selectedGlass === null ? 'disabled' : ''}>确认并揭晓 <span aria-hidden="true">→</span></button>`;
  }
  if (state.phase === 'reveal') return '<button type="button" class="primary" data-action="resolve">干杯揭晓 <span aria-hidden="true">→</span></button>';
  if (state.phase === 'result') return '<button type="button" class="primary" data-action="next">继续下一回合 <span aria-hidden="true">→</span></button>';
  return '<button type="button" class="primary" data-action="restart">重新开始挑战 <span aria-hidden="true">↻</span></button>';
}

function goddessPortraitAsset(): string {
  if (state.phase === 'shop' || state.phase === 'victory' || state.goddessAlcohol / Math.max(1, state.goddessLimit) >= 0.75) {
    return 'T_FAM_PUKE_A_01_BACK_0001';
  }
  if (state.phase === 'gameOver' && state.winner === 'goddess') {
    return 'T_FAM_WIN_A_TYPEA_BACK_0004';
  }
  if (state.lastFamSkill) {
    return 'T_FAM_TRICK_TYPE-CARD_0012';
  }
  if (state.phase === 'result') {
    return 'T_FAM_RESULT_A_TYPEA_01_BACK_0013';
  }
  return 'T_FAM_CHEERS_A_TYPEA_0012';
}

function render(focusSelector?: string) {
  try { localStorage.setItem(SAVE_KEY, JSON.stringify(state)); } catch { /* Ignore */ }
  audio.playBgm(state.activeBgm);
  const level = allLevels[state.levelIndex] ?? allLevels[0];
  const isDrunk = state.playerAlcohol / Math.max(1, state.playerLimit) >= 0.6;
  const frames = mediaManifest.animations[currentAnimKey()];
  const famSrc = frames && frames.length > 0 ? frames[animFrameIndex % frames.length] : `./media/fam/${goddessPortraitAsset()}.png`;

  app.querySelector('.screen')?.remove();
  const screen = document.createElement('main');
  screen.className = `screen ${isDrunk ? 'drunk' : ''}`;
  screen.innerHTML = `
    <header>
      <div class="brand"><span class="brand-mark" aria-hidden="true">✦</span><span>PUKEY GODDESS <b>地狱酒馆</b></span></div>
      <div class="header-actions">
        <span class="coin-pill">🪙 ${state.coins}</span>
        <button type="button" class="icon-btn" aria-label="${audio.isMuted() ? '开启声音' : '静音'}" data-action="mute">${audio.isMuted() ? '🔇' : '🔊'}</button>
        <button type="button" class="icon-btn" aria-label="重新开始" title="重新开始" data-action="restart">↻</button>
      </div>
    </header>
    <section class="hero">
      <div class="eyebrow">LEVEL ${state.levelIndex + 1}/${allLevels.length} <i></i> ROUND ${state.roundIndex + 1}/${level?.rounds.length ?? 3} <i></i> TURN ${state.turnCount}</div>
      <h1>今夜，<em>谁先醉？</em></h1>
      <p class="subtitle">已解锁 ${state.unlockedDrinks.length} 种酒 · 契约 ${state.ownedSouls.length} 个灵魂${state.toleranceShield > 0 ? ` · 护盾 ${state.toleranceShield}` : ''}</p>
    </section>
    <section class="duel" aria-label="双方醉意状态">
      <article class="portrait goddess">
        <div class="portrait-art" data-action="talk" title="点击与女神互动"><div class="halo"></div><img class="fam-portrait-img" src="${famSrc}" alt="女神立绘" onerror="this.hidden=true" /><div class="silhouette" aria-hidden="true">♀</div><span class="portrait-tag">THE GODDESS</span></div>
        ${activeSpeech ? `<div class="speech-bubble">「${escapeHTML(activeSpeech)}」</div>` : ''}
        <div class="player-name">女神 <span>${state.difficulty === 'hard' ? '困难' : '对手'}</span></div>
        ${meter('醉意', state.goddessAlcohol, state.goddessLimit, 'rose')}
      </article>
      <div class="versus" aria-hidden="true"><span>VS</span><i></i></div>
      <article class="portrait you">
        <div class="portrait-art"><div class="halo"></div><div class="silhouette" aria-hidden="true">你</div><span class="portrait-tag">PLAYER ONE</span></div>
        <div class="player-name">你 <span>玩家</span></div>
        ${meter('醉意', state.playerAlcohol, state.playerLimit, 'gold')}
      </article>
    </section>
    ${state.phase === 'shop' ? renderShop() : `
    <section class="table-area">
      <div class="section-head">
        <div><span class="kicker">${state.phase === 'intro' ? 'READY' : 'YOUR MOVE'}</span><h2>${state.phase === 'intro' ? '准备开局' : '桌面酒杯'}</h2></div>
        <span class="count">${state.glasses.length} 杯待选</span>
      </div>
      <div class="glasses">${renderGlasses()}</div>
      ${renderSkills()}
      <div class="message" role="status" aria-live="polite"><span class="message-dot" aria-hidden="true"></span><span>${escapeHTML(state.lastMessage)}</span></div>
      ${currentAction()}
    </section>`}
    ${renderDrawer()}
    <footer>
      <span>离线版 · 官方真实规则</span>
      <div class="footer-btns">
        <button type="button" data-action="endings">结局 (${state.unlockedEndings.length})</button>
        <button type="button" data-action="help">规则说明</button>
      </div>
    </footer>`;
  app.append(screen);
  if (focusSelector) screen.querySelector<HTMLElement>(focusSelector)?.focus({ preventScroll: true });
}

app.addEventListener('click', (event) => {
  audio.unlock();
  const origin = event.target instanceof Element ? event.target : null;
  const target = origin?.closest<HTMLElement>('[data-action], [data-glass], [data-skill], [data-buy-soul], [data-difficulty]');
  if (!target) return;

  let focusSelector: string | undefined;
  if (target.dataset.glass !== undefined) {
    const id = Number(target.dataset.glass);
    state = selectGlass(state, id);
    focusSelector = `[data-glass="${id}"]`;
  } else if (target.dataset.skill) {
    state = usePlayerSkill(state, target.dataset.skill);
  } else if (target.dataset.buySoul) {
    state = buySoul(state, target.dataset.buySoul);
  } else if (target.dataset.difficulty) {
    state = newGame(target.dataset.difficulty as Difficulty, state.unlockedEndings);
  } else {
    switch (target.dataset.action) {
      case 'start':
        state = startGame(state, Math.random() < 0.5 ? 1 : 2);
        triggerVoiceLine('battle');
        break;
      case 'auto':
        state = giveTurnToPlayer(state);
        triggerVoiceLine('battle');
        break;
      case 'confirm':
        state = confirmSelection(state);
        break;
      case 'resolve':
        state = resolveRound(state);
        triggerVoiceLine(state.phase === 'shop' ? 'bar' : 'battle');
        break;
      case 'next':
        state = nextRound(state);
        break;
      case 'leave-shop':
        state = leaveShopToNextStage(state);
        triggerVoiceLine('battle');
        break;
      case 'talk':
        triggerVoiceLine(state.phase === 'shop' ? 'bar' : 'battle');
        break;
      case 'restart':
        state = newGame(state.difficulty, state.unlockedEndings);
        drawer = 'none';
        break;
      case 'help':
        drawer = drawer === 'help' ? 'none' : 'help';
        break;
      case 'endings':
        drawer = drawer === 'endings' ? 'none' : 'endings';
        break;
      case 'close-drawer':
        drawer = 'none';
        break;
      case 'mute':
        audio.toggleMute();
        break;
      default:
        return;
    }
  }
  render(focusSelector);
});

render();
