import * as THREE from 'three';

export class HellBarScene {
  private renderer: THREE.WebGLRenderer | null = null;
  private scene = new THREE.Scene();
  private camera = new THREE.PerspectiveCamera(46, 1, 0.1, 100);
  private candleLight: THREE.PointLight;
  private moodLight: THREE.PointLight;
  private particles: THREE.Points;
  private drunkRatio = 0;
  private exploreMode = false;
  private reducedMotion = window.matchMedia?.('(prefers-reduced-motion: reduce)').matches ?? false;
  private clock = new THREE.Clock();

  constructor(private container: HTMLElement) {
    const canvas = document.createElement('canvas');
    canvas.className = 'bar-canvas';
    canvas.setAttribute('aria-hidden', 'true');
    container.append(canvas);

    this.scene.background = new THREE.Color('#0f0b12');
    this.scene.fog = new THREE.FogExp2('#120c16', 0.065);
    this.camera.position.set(0, 2.4, 8.2);

    this.scene.add(new THREE.HemisphereLight(0xffd7b0, 0x1b1024, 1.9));
    this.candleLight = new THREE.PointLight(0xff9848, 32, 22);
    this.candleLight.position.set(1.2, 3.6, 2.2);
    this.scene.add(this.candleLight);

    this.moodLight = new THREE.PointLight(0xb84672, 18, 24);
    this.moodLight.position.set(-3.8, 3.2, -1.5);
    this.scene.add(this.moodLight);

    // Bar counter
    const counter = new THREE.Mesh(
      new THREE.BoxGeometry(15, 0.45, 4.2),
      new THREE.MeshStandardMaterial({ color: '#3b211c', roughness: 0.55, metalness: 0.15 }),
    );
    counter.position.set(0, -0.35, 0);
    this.scene.add(counter);

    // Back shelves + glowing hell bottles
    const shelfMat = new THREE.MeshStandardMaterial({ color: '#24141b', roughness: 0.75 });
    for (let row = 0; row < 2; row += 1) {
      const shelf = new THREE.Mesh(new THREE.BoxGeometry(11, 0.14, 0.8), shelfMat);
      shelf.position.set(0, 1.1 + row * 1.35, -3.2);
      this.scene.add(shelf);
      for (let i = -4; i <= 4; i += 1) {
        const hueColor = (i + row) % 3 === 0 ? '#e3ab5e' : (i + row) % 3 === 1 ? '#b84266' : '#4fa694';
        const bottle = new THREE.Mesh(
          new THREE.CylinderGeometry(0.11, 0.14, 0.68, 12),
          new THREE.MeshStandardMaterial({
            color: hueColor,
            emissive: hueColor,
            emissiveIntensity: 0.25,
            roughness: 0.25,
            metalness: 0.2,
          }),
        );
        bottle.position.set(i * 1.15, 1.52 + row * 1.35, -3.15);
        this.scene.add(bottle);
      }
    }

    // Floating dust particles
    const count = 80;
    const positions = new Float32Array(count * 3);
    for (let i = 0; i < count; i += 1) {
      positions[i * 3] = (Math.random() - 0.5) * 14;
      positions[i * 3 + 1] = Math.random() * 5.5;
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

    if (typeof ResizeObserver !== 'undefined') {
      new ResizeObserver(() => this.resize()).observe(container);
    } else {
      window.addEventListener('resize', () => this.resize(), { passive: true });
    }
    this.resize();
    if (!this.reducedMotion) this.animate();
  }

  setMood(drunkRatio: number, exploreMode: boolean) {
    this.drunkRatio = Math.max(0, Math.min(1, drunkRatio));
    this.exploreMode = exploreMode;
    this.moodLight.intensity = 16 + this.drunkRatio * 24;
    if (this.reducedMotion && this.renderer) {
      this.camera.position.z = exploreMode ? 9.6 : 8.2;
      this.renderer.render(this.scene, this.camera);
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
    this.candleLight.intensity = 28 + Math.sin(t * 5.3) * 3.5 + Math.cos(t * 8.1) * 1.8;
    const sway = this.drunkRatio * 0.25;
    this.camera.position.x = Math.sin(t * 0.7) * (0.18 + sway);
    this.camera.position.y = 2.4 + Math.cos(t * 0.5) * (0.08 + sway * 0.5);
    const targetZ = this.exploreMode ? 9.5 : 8.2;
    this.camera.position.z += (targetZ - this.camera.position.z) * 0.05;
    this.camera.lookAt(0, 1.1, -1.2);
    this.particles.rotation.y = t * 0.03;
    this.renderer.render(this.scene, this.camera);
    requestAnimationFrame(this.animate);
  };
}
