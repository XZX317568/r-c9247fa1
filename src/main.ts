import * as THREE from 'three';
import { newGame, nextRound, resolveRound, selectGlass, startGame, type GameState } from './game';
import './style.css';

const app = document.querySelector<HTMLDivElement>('#app')!;
let state = newGame();
const saved = localStorage.getItem('pukey-prototype-save');
if (saved) { try { state = JSON.parse(saved) as GameState; } catch { localStorage.removeItem('pukey-prototype-save'); } }

const backdrop = document.createElement('canvas');
backdrop.className = 'bar-canvas';
app.append(backdrop);
const scene = new THREE.Scene(); scene.background = new THREE.Color('#130e14');
const camera = new THREE.PerspectiveCamera(45, 1, 0.1, 100); camera.position.set(0, 2.5, 8);
const renderer = new THREE.WebGLRenderer({ canvas: backdrop, alpha: false, antialias: true });
renderer.setPixelRatio(Math.min(devicePixelRatio, 1.5));
scene.add(new THREE.HemisphereLight(0xffd6ad, 0x17101d, 2.3));
const light = new THREE.PointLight(0xff9d54, 28, 20); light.position.set(1, 4, 2); scene.add(light);
const counter = new THREE.Mesh(new THREE.BoxGeometry(14, .35, 4), new THREE.MeshStandardMaterial({ color: '#40251f', roughness: .65 })); counter.position.set(0, -.3, 0); scene.add(counter);
for (let i = 0; i < 5; i++) { const orb = new THREE.Mesh(new THREE.SphereGeometry(.13, 16, 12), new THREE.MeshStandardMaterial({ color: i % 2 ? '#e1ad67' : '#a74c66', emissive: i % 2 ? '#4a2b12' : '#421725' })); orb.position.set(-3.3 + i * 1.65, .2, -1.1); scene.add(orb); }
function resize() { const w = app.clientWidth, h = app.clientHeight; renderer.setSize(w, h, false); camera.aspect = w / h; camera.updateProjectionMatrix(); }
new ResizeObserver(resize).observe(app); resize();
function animate() { renderer.render(scene, camera); requestAnimationFrame(animate); }
animate();

function safe(text: string) { const node = document.createElement('span'); node.textContent = text; return node.innerHTML; }
function render() {
  localStorage.setItem('pukey-prototype-save', JSON.stringify(state));
  const meter = (label: string, value: number, limit: number, cls: string) => `<div class="meter ${cls}"><div class="meter-line"><span>${label}</span><strong>${value}<small> / ${limit}</small></strong></div><div class="meter-track"><i style="width:${Math.min(100, value / limit * 100)}%"></i></div></div>`;
  const drinks = state.glasses.map((drink) => `<button title="${drink.sourceAsset}" class="glass ${state.selectedGlass === drink.id ? 'selected' : ''}" data-glass="${drink.id}" ${state.phase !== 'choose' || state.currentTurn !== 'player' ? 'disabled' : ''}><span class="glass-icon">${drink.trick === 'safe' ? '✦' : drink.trick === 'strong' ? '♨' : drink.trick === 'reverse' ? '☾' : '◉'}</span><span class="glass-name">${safe(drink.name)}</span><span class="glass-strength">${drink.alcohol === 0 ? '无酒精' : `烈度 ${'●'.repeat(drink.alcohol)}`}</span></button>`).join('');
  let action = '';
  if (state.phase === 'intro') action = '<button class="primary" data-action="start">开始对局 <span>→</span></button>';
  else if (state.phase === 'choose' && state.currentTurn === 'player') action = '<button class="primary" data-action="pick" ' + (state.selectedGlass === null ? 'disabled' : '') + '>选好了，碰杯 <span>→</span></button>';
  else if (state.phase === 'choose' && state.currentTurn === 'goddess') action = '<button class="primary" data-action="auto">女神正在挑选… <span>✦</span></button>';
  else if (state.phase === 'reveal') action = '<button class="primary" data-action="resolve">揭晓酒杯 <span>→</span></button>';
  else if (state.phase === 'result') action = '<button class="primary" data-action="next">继续下一轮 <span>→</span></button>';
  else action = `<button class="primary" data-action="restart">再来一局 <span>↻</span></button>`;
  app.querySelector('.screen')?.remove();
  const screen = document.createElement('main'); screen.className = 'screen';
  screen.innerHTML = `<header><div class="brand"><span class="brand-mark">✦</span><span>AFTER HOURS <b>酒吧对决</b></span></div><button class="icon-btn" aria-label="重置游戏" data-action="restart">↻</button></header><section class="hero"><div class="eyebrow">ROUND ${String(state.round).padStart(2, '0')} <i></i> DRINK OR BE DRUNK</div><h1>今夜，<em>谁先醉？</em></h1><p class="subtitle">选一杯你敢喝的。女神也会选一杯。</p></section><section class="duel"><article class="portrait goddess"><div class="portrait-art"><div class="halo"></div><div class="silhouette">♀</div><span class="portrait-tag">THE GODDESS</span></div><div class="player-name">酒吧女神 <span>对手</span></div>${meter('醉意', state.goddessAlcohol, state.goddessLimit, 'rose')}</article><div class="versus"><span>VS</span><i></i></div><article class="portrait you"><div class="portrait-art"><div class="halo"></div><div class="silhouette">你</div><span class="portrait-tag">PLAYER ONE</span></div><div class="player-name">你 <span>玩家</span></div>${meter('醉意', state.playerAlcohol, state.playerLimit, 'gold')}</article></section><section class="table-area"><div class="section-head"><div><span class="kicker">YOUR MOVE</span><h2>挑选一杯</h2></div><span class="count">${state.glasses.length} 杯待选</span></div><div class="glasses">${drinks}</div><div class="message"><span class="message-dot"></span><span>${safe(state.lastMessage)}</span></div>${action}</section><footer><span>离线原型 · 规则暂定</span><button data-action="help">玩法说明</button></footer>`;
  app.append(screen);
}

app.addEventListener('click', (event) => {
  const target = (event.target as HTMLElement).closest<HTMLElement>('[data-action], [data-glass]'); if (!target) return;
  if (target.dataset.glass !== undefined) state = selectGlass(state, Number(target.dataset.glass));
  else switch (target.dataset.action) {
    case 'start': state = startGame(state, Math.floor(Math.random() * 2) + 1); break;
    case 'pick': state = { ...state, lastMessage: '酒杯锁定。按下揭晓，看看双方的选择。', phase: 'reveal' }; break;
    case 'resolve': state = resolveRound(state); break;
    case 'next': state = nextRound(state); break;
    case 'restart': state = newGame(); break;
    case 'auto': state = { ...state, currentTurn: 'player', lastMessage: '女神选好了。现在轮到你。' }; break;
    case 'help': state = { ...state, lastMessage: '选一杯并揭晓。醉意超过上限就会输；当前数值和特效为原型占位规则。' }; break;
  }
  render();
});
render();
