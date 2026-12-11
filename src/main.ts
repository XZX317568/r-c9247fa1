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
import storyData from './generated/storyData.json';
import { audio } from './audio';
import { HellBarScene } from './scene3d';
import './style.css';

const SAVE_KEY = '{{SECRET_j59y9q7q}}';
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
let shopTab: 'souls' | 'search' = 'souls';
let searchedPoints = new Set<string>();
let storyQueue: string[] = [];
let storyTitle = '';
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

function openStory(title: string, lines: string[], voiceMode: 'battle' | 'bar' = 'bar') {
  const valid = lines.filter((l) => l && l.trim().length > 0);
  if (valid.length === 0) return;
  storyTitle = title;
  storyQueue = [...valid];
  triggerVoiceLine(voiceMode);
}

function investigatePoint(asset: string) {
  const pt = storyData.interactPoints.find((p) => p.asset === asset);
  if (!pt || searchedPoints.has(pt.asset)) return;
  searchedPoints.add(pt.asset);
  state = { ...state, coins: state.coins + pt.rewardCoins, lastMessage: `调查了 ${pt.id}，获得 ${pt.rewardCoins} 硬币！` };
  const idx = searchedPoints.size % Math.max(1, storyData.memoryFragments.length);
  openStory(`3D 探索调查 · ${pt.id}`, storyData.memoryFragments.slice(idx, idx + 2), 'bar');
  render();
}

const barScene = new HellBarScene(app, {
  onGlassClick: (id) => {
    audio.unlock();
    if (storyQueue.length > 0 || drawer !== 'none') return;
    state = selectGlass(state, id);
    render();
  },
  onGoddessClick: () => {
    audio.unlock();
    if (storyQueue.length > 0 || drawer !== 'none') return;
    triggerVoiceLine(state.phase === 'shop' ? 'bar' : 'battle');
    render();
  },
  onPropClick: (asset) => {
    audio.unlock();
    if (storyQueue.length > 0 || drawer !== 'none') return;
    investigatePoint(asset);
  },
});

window.setInterval(() => {
  const frames = mediaManifest.animations[currentAnimKey()];
  if (!frames || frames.length === 0) return;
  animFrameIndex = (animFrameIndex + 1) % frames.length;
  barScene.setGoddessFrame(frames[animFrameIndex]);
}, 150);

function escapeHTML(text: string): string {
  return text.replace(/[&<>"']/g, (ch) => ({
    '&': '&amp;',
    '<': '&lt;',
    '>': '&gt;',
    '"': '&quot;',
    "'": '&#39;',
  })[ch]!);
}

function miniMeter(label: string, value: number, limit: number, tone: 'rose' | 'gold'): string {
  const pct = Math.max(0, Math.min(100, (value / Math.max(1, limit)) * 100));
  return `
    <div class="hud-meter ${tone}">
      <div class="hud-meter-top"><span>${label}</span><b>${value}/${limit}</b></div>
      <div class="hud-meter-bar"><i style="width:${pct}%"></i></div>
    </div>`;
}

function renderSkills(): string {
  if (state.phase === 'intro' || state.phase === 'shop') return '';
  const disabled = state.phase !== 'choose' || state.currentTurn !== 'player';
  if (state.playerHandSkills.length === 0) return '';
  const items = state.playerHandSkills.map((asset) => {
    const def = playerSkillByAsset.get(asset);
    const name = def?.name ?? asset;
    const imgHtml = def?.icon
      ? `<img class="skill-img" src="./media/cards/${escapeHTML(def.icon)}.png" alt="" onerror="this.hidden=true" />`
      : '';
    return `
      <button type="button" class="skill-chip" data-skill="${escapeHTML(asset)}" ${disabled ? 'disabled' : ''}>
        ${imgHtml}<span>${escapeHTML(name)}</span>
      </button>`;
  }).join('');
  return `<div class="skills-bar">${items}</div>`;
}

function renderGlassQuickTags(): string {
  if (state.phase === 'intro' || state.phase === 'shop') return '';
  return `<div class="glass-tags">${state.glasses.map((g) => {
    const sel = state.selectedGlass === g.id;
    const opp = state.goddessGlass === g.id && state.phase !== 'result';
    const show = g.revealed || state.phase === 'result' || state.phase === 'gameOver' || state.phase === 'victory';
    const text = show ? `${escapeHTML(g.name)} ${g.alcohol >= 0 ? '+' : ''}${g.alcohol}${g.multiplied ? '×2' : ''}` : `杯 #${g.id + 1}`;
    return `<button type="button" class="glass-tag ${sel ? 'sel' : ''} ${opp ? 'opp' : ''}" data-glass="${g.id}" ${state.phase !== 'choose' || state.currentTurn !== 'player' || opp ? 'disabled' : ''}>${text}${opp ? ' (女神)' : ''}</button>`;
  }).join('')}</div>`;
}

function renderShopPanel(): string {
  if (state.phase !== 'shop') return '';
  const cards = state.shopOffers.map((asset) => {
    const soul = soulByAsset.get(asset);
    if (!soul) return '';
    const canAfford = state.coins >= soul.requiredCoin;
    return `
      <button type="button" class="shop-card" data-buy-soul="${escapeHTML(asset)}" ${canAfford ? '' : 'disabled'}>
        <div class="shop-head"><strong>${escapeHTML(soul.name)}</strong><span>🪙 ${soul.requiredCoin}</span></div>
        <p>${escapeHTML(soul.descriptionSub || soul.descriptionMain || '契约灵魂获得永久加成')}</p>
      </button>`;
  }).join('');

  return `
    <div class="hud-panel">
      <div class="difficulty-row">
        <button type="button" class="mode-btn ${shopTab === 'souls' ? 'active' : ''}" data-shop-tab="souls">灵魂酒吧 (🪙 ${state.coins})</button>
        <button type="button" class="mode-btn ${shopTab === 'search' ? 'active' : ''}" data-shop-tab="search">3D 房间探索</button>
      </div>
      ${shopTab === 'souls'
        ? `<div class="shop-grid">${cards || '<p class="skills-empty">本轮灵魂已全部契约</p>'}</div>`
        : '<div class="explore-tip">👆 左右滑动画面旋转 3D 酒吧视角，直接点击发光的 3D 物件进行调查！</div>'}
      <button type="button" class="primary" data-action="leave-shop">结束探索，前往下一轮 →</button>
    </div>`;
}

function renderDrawer(): string {
  if (drawer === 'help') {
    return `
      <div class="story-overlay">
        <div class="story-box">
          <div class="story-header"><span>✦ 第一人称 3D 操作指南</span><button type="button" data-action="close-drawer">关闭</button></div>
          <p class="story-text">• 直接点击吧台上的 3D 立体酒杯即可选杯，点击吧台对面的女神可触发原版配音互动。<br/>• 击败女神后切换到「3D 房间探索」，左右滑动屏幕旋转镜头，点击发光 3D 物件触发原版记忆剧情。</p>
        </div>
      </div>`;
  }
  if (drawer === 'endings') {
    const items = endingThumbnails.map((e) => {
      const unlocked = state.unlockedEndings.includes(e.id);
      return `<div class="ending-item ${unlocked ? 'unlocked' : ''}">${unlocked ? `<img src="./media/endings/${e.id}.png" alt="" onerror="this.hidden=true" />` : '<span class="ending-lock">🔒</span>'}<span>${unlocked ? escapeHTML(e.title) : '未解锁结局'}</span></div>`;
    }).join('');
    return `
      <div class="story-overlay">
        <div class="story-box">
          <div class="story-header"><span>✦ 结局画廊 (${state.unlockedEndings.length}/${endingThumbnails.length})</span><button type="button" data-action="close-drawer">关闭</button></div>
          <div class="endings-grid">${items}</div>
        </div>
      </div>`;
  }
  return '';
}

function renderStoryOverlay(): string {
  if (storyQueue.length === 0) return '';
  return `
    <div class="story-overlay" role="dialog" aria-modal="true">
      <div class="story-box">
        <div class="story-header"><span>✦ ${escapeHTML(storyTitle)}</span><button type="button" data-action="story-skip">跳过</button></div>
        <p class="story-text">${escapeHTML(storyQueue[0])}</p>
        <button type="button" class="primary" data-action="story-next">${storyQueue.length > 1 ? `继续 (${storyQueue.length - 1})` : '结束对话'} →</button>
      </div>
    </div>`;
}

function currentAction(): string {
  if (state.phase === 'intro') {
    return `
      <div class="difficulty-row">
        <button type="button" class="mode-btn ${state.difficulty === 'normal' ? 'active' : ''}" data-difficulty="normal">普通模式</button>
        <button type="button" class="mode-btn ${state.difficulty === 'hard' ? 'active' : ''}" data-difficulty="hard">困难模式 (×1.5)</button>
      </div>
      <button type="button" class="primary" data-action="start">坐上吧台 · 掷硬币开局 →</button>`;
  }
  if (state.phase === 'shop') return '';
  if (state.phase === 'choose' && state.currentTurn === 'goddess') {
    return '<button type="button" class="primary" data-action="auto">女神已落杯，开始你的选择 ✦</button>';
  }
  if (state.phase === 'choose') {
    return `<button type="button" class="primary" data-action="confirm" ${state.selectedGlass === null ? 'disabled' : ''}>${state.selectedGlass === null ? '请直接点击桌面 3D 酒杯' : '举杯确认并揭晓 →'}</button>`;
  }
  if (state.phase === 'reveal') return '<button type="button" class="primary" data-action="resolve">干杯揭晓 →</button>';
  if (state.phase === 'result') return '<button type="button" class="primary" data-action="next">继续下一回合 →</button>';
  return '<button type="button" class="primary" data-action="restart">重新挑战 ↻</button>';
}

function render() {
  try { localStorage.setItem(SAVE_KEY, JSON.stringify(state)); } catch { /* Ignore */ }
  audio.playBgm(state.activeBgm);

  const frames = mediaManifest.animations[currentAnimKey()];
  if (frames && frames.length > 0) barScene.setGoddessFrame(frames[animFrameIndex % frames.length]);

  barScene.syncState({
    glasses: state.glasses,
    selectedGlass: state.selectedGlass,
    goddessGlass: state.goddessGlass,
    phase: state.phase,
    drunkRatio: state.playerAlcohol / Math.max(1, state.playerLimit),
    exploreMode: state.phase === 'shop' && shopTab === 'search',
    searchedPoints,
    interactAssets: storyData.interactPoints.map((p) => p.asset),
  });

  const level = allLevels[state.levelIndex] ?? allLevels[0];
  app.querySelector('.hud-layer')?.remove();
  const hud = document.createElement('div');
  hud.className = 'hud-layer';
  hud.innerHTML = `
    <header class="hud-top">
      <div class="hud-top-row">
        <span class="hud-badge">LV.${state.levelIndex + 1}/${allLevels.length} · R${state.roundIndex + 1}/${level?.rounds.length ?? 3}</span>
        <div class="header-actions">
          <span class="coin-pill">🪙 ${state.coins}</span>
          <button type="button" class="icon-btn" data-action="mute">${audio.isMuted() ? '🔇' : '🔊'}</button>
          <button type="button" class="icon-btn" data-action="endings">🏆</button>
          <button type="button" class="icon-btn" data-action="help">?</button>
          <button type="button" class="icon-btn" data-action="restart">↻</button>
        </div>
      </div>
      <div class="hud-meters">
        ${miniMeter('女神醉意', state.goddessAlcohol, state.goddessLimit, 'rose')}
        ${miniMeter('你的醉意', state.playerAlcohol, state.playerLimit, 'gold')}
      </div>
      ${activeSpeech ? `<div class="speech-float">「${escapeHTML(activeSpeech)}」</div>` : ''}
    </header>
    <section class="hud-bottom">
      ${state.phase === 'shop' ? renderShopPanel() : `
        <div class="hud-panel">
          ${renderGlassQuickTags()}
          ${renderSkills()}
          <div class="hud-msg">${escapeHTML(state.lastMessage)}</div>
          ${currentAction()}
        </div>`}
    </section>
    ${renderDrawer()}
    ${renderStoryOverlay()}`;
  app.append(hud);
}

app.addEventListener('click', (event) => {
  audio.unlock();
  const origin = event.target instanceof Element ? event.target : null;
  const target = origin?.closest<HTMLElement>('[data-action], [data-glass], [data-skill], [data-buy-soul], [data-difficulty], [data-shop-tab]');
  if (!target) return;

  if (target.dataset.glass !== undefined) {
    state = selectGlass(state, Number(target.dataset.glass));
  } else if (target.dataset.skill) {
    state = usePlayerSkill(state, target.dataset.skill);
  } else if (target.dataset.buySoul) {
    state = buySoul(state, target.dataset.buySoul);
  } else if (target.dataset.shopTab) {
    shopTab = target.dataset.shopTab as 'souls' | 'search';
  } else if (target.dataset.difficulty) {
    state = newGame(target.dataset.difficulty as Difficulty, state.unlockedEndings);
  } else {
    switch (target.dataset.action) {
      case 'start':
        state = startGame(state, Math.random() < 0.5 ? 1 : 2);
        openStory('序幕 · 地狱酒馆', storyData.openingStory.slice(0, 3), 'battle');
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
      case 'leave-shop': {
        const prevLevel = state.levelIndex;
        state = leaveShopToNextStage(state);
        shopTab = 'souls';
        if (state.levelIndex !== prevLevel && storyData.chapterStories[state.levelIndex]) {
          openStory(`第 ${state.levelIndex + 1} 关 · 章节剧情`, storyData.chapterStories[state.levelIndex].slice(0, 3), 'battle');
        } else {
          triggerVoiceLine('battle');
        }
        break;
      }
      case 'story-next':
        storyQueue.shift();
        if (storyQueue.length > 0) triggerVoiceLine(state.phase === 'shop' ? 'bar' : 'battle');
        break;
      case 'story-skip':
        storyQueue = [];
        break;
      case 'restart':
        state = newGame(state.difficulty, state.unlockedEndings);
        searchedPoints.clear();
        drawer = 'none';
        storyQueue = [];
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
  render();
});

render();
