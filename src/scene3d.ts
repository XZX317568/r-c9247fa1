import * as THREE from 'three';
import type { TableGlass } from './game';

export type SceneCallbacks = {
  onGlassClick: (id: number) => void;
  onGoddessClick: () => void;
  onPropClick: (asset: string) => void;
};

export type SceneSyncState = {
  glasses: TableGlass[];
  selectedGlass: number | null;
  goddessGlass: number | null;
  phase: string;
  drunkRatio: number;
  exploreMode: boolean;
  searchedPoints: Set<string>;
  interactAssets: string[];
};

type GlassRig = {
  id: number;
  group: THREE.Group;
  liquidMat: THREE.MeshStandardMaterial;
  ringMat: THREE.MeshBasicMaterial;
  baseX: number;
};

export class HellBarScene {
  private renderer: THREE.WebGLRenderer | null = null;
  private scene = new THREE.Scene();
  private camera = new THREE.PerspectiveCamera(48, 1, 0.1, 100);
  private raycaster = new THREE.Raycaster();
  private pointer = new THREE.Vector2();
  private textureLoader = new THREE.TextureLoader();
  private textureCache = new Map<string, THREE.Texture>();

  private candleLight: THREE.PointLight;
  private moodLight: THREE.PointLight;
  private particles: THREE.Points;
  private goddessMesh: THREE.Mesh;
  private goddessMat: THREE.MeshBasicMaterial;
  private glassRigs: GlassRig[] = [];
  private exploreProps = new Map<string, THREE.Group>();

  private drunkRatio = 0;
  private exploreMode = false;
  private focusGlassId: number | null = null;
  private isRevealing = false;
  private yaw = 0;
  private targetYaw = 0;
  private dragging = false;
  private dragStartX = 0;
  private dragMoved = false;
  private reducedMotion = window.matchMedia?.('(prefers-reduced-motion: reduce)').matches ?? false;
  private clock = new THREE.Clock();

  constructor(private container: HTMLElement, private callbacks: SceneCallbacks) {
    const canvas = document.createElement('canvas');
    canvas.className = 'bar-canvas-3d';
    container.append(canvas);

    this.scene.background = new THREE.Color('#0c0810');
    this.scene.fog = new THREE.FogExp2('#100a15', 0.055);
    this.camera.position.set(0, 2.15, 5.4);

    this.scene.add(new THREE.HemisphereLight(0xffe0be, 0x1b0f26, 2.2));
    this.candleLight = new THREE.PointLight(0xff9b4a, 38, 22);
    this.candleLight.position.set(1.3, 3.2, 1.8);
    this.scene.add(this.candleLight);

    this.moodLight = new THREE.PointLight(0xc24274, 22, 24);
    this.moodLight.position.set(-3.2, 2.8, -1.2);
    this.scene.add(this.moodLight);

    // Rich gothic bar counter
    const counter = new THREE.Mesh(
      new THREE.BoxGeometry(12, 0.55, 3.4),
      new THREE.MeshStandardMaterial({ color: '#3b201b', roughness: 0.45, metalness: 0.18 }),
    );
    counter.position.set(0, 0.25, 0.6);
    this.scene.add(counter);

    // Table velvet mat
    const mat = new THREE.Mesh(
      new THREE.BoxGeometry(4.4, 0.04, 1.5),
      new THREE.MeshStandardMaterial({ color: '#2b101b', roughness: 0.85 }),
    );
    mat.position.set(0, 0.54, 1.15);
    this.scene.add(mat);

    // Back wall + gothic shelves + glowing bottles
    const backWall = new THREE.Mesh(
      new THREE.BoxGeometry(18, 9, 0.4),
      new THREE.MeshStandardMaterial({ color: '#170f1a', roughness: 0.9 }),
    );
    backWall.position.set(0, 3.2, -4.5);
    this.scene.add(backWall);

    const shelfMat = new THREE.MeshStandardMaterial({ color: '#26141d', roughness: 0.7 });
    for (let row = 0; row < 2; row += 1) {
      const shelf = new THREE.Mesh(new THREE.BoxGeometry(11, 0.14, 0.7), shelfMat);
      shelf.position.set(0, 1.55 + row * 1.25, -3.9);
      this.scene.add(shelf);
      for (let i = -4; i <= 4; i += 1) {
        const col = (i + row) % 3 === 0 ? '#e3ab5e' : (i + row) % 3 === 1 ? '#b84266' : '#4fa694';
        const b = new THREE.Mesh(
          new THREE.CylinderGeometry(0.1, 0.13, 0.62, 12),
          new THREE.MeshStandardMaterial({ color: col, emissive: col, emissiveIntensity: 0.28, roughness: 0.25 }),
        );
        b.position.set(i * 1.12, 1.93 + row * 1.25, -3.85);
        this.scene.add(b);
      }
    }

    // Goddess 3D standing portrait plane across the bar counter
    this.goddessMat = new THREE.MeshBasicMaterial({
      color: 0xffffff,
      transparent: true,
      side: THREE.DoubleSide,
      alphaTest: 0.05,
    });
    this.goddessMesh = new THREE.Mesh(new THREE.PlaneGeometry(4.6, 2.75), this.goddessMat);
    this.goddessMesh.position.set(0, 2.05, -1.35);
    this.goddessMesh.userData = { kind: 'goddess' };
    this.scene.add(this.goddessMesh);

    // 3 interactive 3D glasses on the bar counter
    const xPositions = [-1.35, 0, 1.35];
    for (let id = 0; id < 3; id += 1) {
      const group = new THREE.Group();
      group.position.set(xPositions[id], 0.56, 1.25);

      // Outer glass body
      const glassBody = new THREE.Mesh(
        new THREE.CylinderGeometry(0.24, 0.18, 0.56, 20, 1, false),
        new THREE.MeshPhysicalMaterial({
          color: '#f5ece4',
          transparent: true,
          opacity: 0.34,
          roughness: 0.12,
          metalness: 0.1,
        }),
      );
      glassBody.position.y = 0.28;
      glassBody.userData = { kind: 'glass', id };
      group.add(glassBody);

      // Inner liquid
      const liquidMat = new THREE.MeshStandardMaterial({
        color: '#a86944',
        emissive: '#3d1f12',
        emissiveIntensity: 0.45,
        roughness: 0.2,
      });
      const liquid = new THREE.Mesh(new THREE.CylinderGeometry(0.2, 0.15, 0.38, 18), liquidMat);
      liquid.position.y = 0.21;
      liquid.userData = { kind: 'glass', id };
      group.add(liquid);

      // Coaster selection glow ring
      const ringMat = new THREE.MeshBasicMaterial({ color: '#e7b876', transparent: true, opacity: 0.25, side: THREE.DoubleSide });
      const ring = new THREE.Mesh(new THREE.RingGeometry(0.24, 0.34, 28), ringMat);
      ring.rotation.x = -Math.PI / 2;
      ring.position.y = 0.01;
      ring.userData = { kind: 'glass', id };
      group.add(ring);

      this.scene.add(group);
      this.glassRigs.push({ id, group, liquidMat, ringMat, baseX: xPositions[id] });
    }

    // Floating dust particles
    const count = 90;
    const positions = new Float32Array(count * 3);
    for (let i = 0; i < count; i += 1) {
      positions[i * 3] = (Math.random() - 0.5) * 14;
      positions[i * 3 + 1] = 0.5 + Math.random() * 5.2;
      positions[i * 3 + 2] = (Math.random() - 0.5) * 8;
    }
    const geom = new THREE.BufferGeometry();
    geom.setAttribute('position', new THREE.BufferAttribute(positions, 3));
    this.particles = new THREE.Points(
      geom,
      new THREE.PointsMaterial({ color: '#f2cfa0', size: 0.055, transparent: true, opacity: 0.55 }),
    );
    this.scene.add(this.particles);

    try {
      this.renderer = new THREE.WebGLRenderer({ canvas, alpha: false, antialias: true });
      this.renderer.setPixelRatio(Math.min(window.devicePixelRatio || 1, 1.5));
    } catch {
      canvas.hidden = true;
      return;
    }

    this.bindInput(canvas);
    if (typeof ResizeObserver !== 'undefined') {
      new ResizeObserver(() => this.resize()).observe(container);
    } else {
      window.addEventListener('resize', () => this.resize(), { passive: true });
    }
    this.resize();
    if (!this.reducedMotion) this.animate();
  }

  setGoddessFrame(url: string) {
    const cached = this.textureCache.get(url);
    if (cached) {
      this.goddessMat.map = cached;
      this.goddessMat.needsUpdate = true;
      return;
    }
    this.textureLoader.load(
      url,
      (tex) => {
        tex.colorSpace = THREE.SRGBColorSpace;
        this.textureCache.set(url, tex);
        this.goddessMat.map = tex;
        this.goddessMat.needsUpdate = true;
      },
      undefined,
      () => {
        // Fallback silently if texture missing
      },
    );
  }

  syncState(sync: SceneSyncState) {
    this.drunkRatio = Math.max(0, Math.min(1, sync.drunkRatio));
    this.exploreMode = sync.exploreMode;
    this.focusGlassId = sync.selectedGlass;
    this.isRevealing = sync.phase === 'reveal';
    this.moodLight.intensity = 18 + this.drunkRatio * 28;
    if (!this.exploreMode) this.targetYaw = 0;

    // Update 3D glasses appearance
    for (const rig of this.glassRigs) {
      const glass = sync.glasses.find((g) => g.id === rig.id);
      rig.group.visible = Boolean(glass) && !sync.exploreMode;
      if (!glass) continue;
      const isSelected = sync.selectedGlass === glass.id;
      const isOpponent = sync.goddessGlass === glass.id && sync.phase !== 'result';
      const showDetail = glass.revealed || sync.phase === 'result' || sync.phase === 'gameOver' || sync.phase === 'victory';

      if (!showDetail) {
        rig.liquidMat.color.set('#7a4b68');
        rig.liquidMat.emissive.set('#2c1428');
      } else if (glass.alcohol < 0) {
        rig.liquidMat.color.set('#4eb8e8');
        rig.liquidMat.emissive.set('#144a6b');
      } else if (glass.alcohol >= 4 || glass.multiplied) {
        rig.liquidMat.color.set('#e04838');
        rig.liquidMat.emissive.set('#6b1510');
      } else {
        rig.liquidMat.color.set('#e0a64b');
        rig.liquidMat.emissive.set('#59370e');
      }

      if (isSelected) {
        rig.ringMat.color.set('#f7d288');
        rig.ringMat.opacity = 0.95;
      } else if (isOpponent) {
        rig.ringMat.color.set('#df7398');
        rig.ringMat.opacity = 0.85;
      } else {
        rig.ringMat.color.set('#e7b876');
        rig.ringMat.opacity = 0.22;
      }
    }

    // Build/update 3D exploration props in the room
    const visibleAssets = sync.interactAssets.slice(0, 6);
    const propCoords: [number, number, number][] = [
      [-3.4, 0.9, -0.4],
      [-2.1, 1.9, -2.8],
      [-0.8, 0.85, 0.3],
      [0.9, 0.85, 0.3],
      [2.2, 1.9, -2.8],
      [3.4, 0.9, -0.4],
    ];
    visibleAssets.forEach((asset, idx) => {
      let propGroup = this.exploreProps.get(asset);
      if (!propGroup) {
        propGroup = new THREE.Group();
        const [x, y, z] = propCoords[idx] ?? [0, 1, -1];
        propGroup.position.set(x, y, z);
        const orb = new THREE.Mesh(
          new THREE.OctahedronGeometry(0.28, 0),
          new THREE.MeshStandardMaterial({
            color: '#f2c879',
            emissive: '#c98532',
            emissiveIntensity: 0.7,
            roughness: 0.2,
          }),
        );
        orb.userData = { kind: 'prop', asset };
        propGroup.add(orb);
        this.scene.add(propGroup);
        this.exploreProps.set(asset, propGroup);
      }
      const done = sync.searchedPoints.has(asset);
      propGroup.visible = sync.exploreMode && !done;
    });

    if (this.reducedMotion && this.renderer) {
      this.renderer.render(this.scene, this.camera);
    }
  }

  private bindInput(canvas: HTMLCanvasElement) {
    canvas.addEventListener('pointerdown', (e) => {
      this.dragging = true;
      this.dragMoved = false;
      this.dragStartX = e.clientX;
    });
    canvas.addEventListener('pointermove', (e) => {
      if (!this.dragging) return;
      const dx = e.clientX - this.dragStartX;
      if (Math.abs(dx) > 6) this.dragMoved = true;
      if (this.exploreMode && this.dragMoved) {
        this.targetYaw = Math.max(-0.85, Math.min(0.85, this.targetYaw - dx * 0.004));
        this.dragStartX = e.clientX;
      }
    });
    canvas.addEventListener('pointerup', (e) => {
      if (!this.dragging) return;
      this.dragging = false;
      if (this.dragMoved) return;
      this.pickAt(e.clientX, e.clientY, canvas);
    });
  }

  private pickAt(clientX: number, clientY: number, canvas: HTMLCanvasElement) {
    const rect = canvas.getBoundingClientRect();
    this.pointer.x = ((clientX - rect.left) / rect.width) * 2 - 1;
    this.pointer.y = -((clientY - rect.top) / rect.height) * 2 + 1;
    this.raycaster.setFromCamera(this.pointer, this.camera);

    const hits = this.raycaster.intersectObjects(this.scene.children, true);
    for (const hit of hits) {
      const data = hit.object.userData;
      if (!data?.kind) continue;
      if (data.kind === 'glass' && !this.exploreMode) {
        this.callbacks.onGlassClick(Number(data.id));
        return;
      }
      if (data.kind === 'prop' && this.exploreMode) {
        this.callbacks.onPropClick(String(data.asset));
        return;
      }
      if (data.kind === 'goddess') {
        this.callbacks.onGoddessClick();
        return;
      }
    }
  }

  private resize() {
    if (!this.renderer) return;
    const w = Math.max(this.container.clientWidth, 1);
    const h = Math.max(this.container.clientHeight, 1);
    this.renderer.setSize(w, h, false);
    this.camera.aspect = w / h;
    this.camera.updateProjectionMatrix();
    this.renderer.render(this.scene, this.camera);
  }

  private animate = () => {
    if (!this.renderer) return;
    const t = this.clock.getElapsedTime();
    this.candleLight.intensity = 34 + Math.sin(t * 5.2) * 4.2 + Math.cos(t * 8.4) * 2.1;

    // Animate 3D glasses floating when selected
    for (const rig of this.glassRigs) {
      const targetY = this.focusGlassId === rig.id ? 0.72 + Math.sin(t * 4) * 0.04 : 0.56;
      rig.group.position.y += (targetY - rig.group.position.y) * 0.12;
    }

    // Animate explore props
    for (const prop of this.exploreProps.values()) {
      if (prop.visible) prop.rotation.y = t * 1.4;
    }

    // Goddess subtle breathing
    this.goddessMesh.position.y = 2.05 + Math.sin(t * 1.8) * 0.035;

    // First-person camera motion + drunk sway + zoom on reveal
    this.yaw += (this.targetYaw - this.yaw) * 0.1;
    const sway = this.drunkRatio * 0.22;
    const targetZ = this.exploreMode ? 6.4 : this.isRevealing ? 4.35 : 5.35;
    this.camera.position.z += (targetZ - this.camera.position.z) * 0.07;
    this.camera.position.x = Math.sin(t * 0.7) * (0.1 + sway) + Math.sin(this.yaw) * 1.6;
    this.camera.position.y = 2.15 + Math.cos(t * 0.5) * (0.05 + sway * 0.4);
    const lookX = Math.sin(this.yaw) * -3.8;
    const lookY = this.isRevealing ? 1.05 : 1.45;
    this.camera.lookAt(lookX, lookY, -1.2);

    this.particles.rotation.y = t * 0.025;
    this.renderer.render(this.scene, this.camera);
    requestAnimationFrame(this.animate);
  };
}
