class AudioController {
  private bgmEl: HTMLAudioElement | null = null;
  private currentTrack: string | null = null;
  private muted = false;
  private unlocked = false;

  unlock() {
    this.unlocked = true;
    if (this.currentTrack && !this.muted) {
      this.playBgm(this.currentTrack);
    }
  }

  isMuted(): boolean {
    return this.muted;
  }

  toggleMute(): boolean {
    this.muted = !this.muted;
    if (this.bgmEl) {
      this.bgmEl.muted = this.muted;
      if (!this.muted && this.unlocked) {
        this.bgmEl.play().catch(() => {});
      }
    }
    return this.muted;
  }

  playBgm(track: string | null) {
    if (!track) return;
    if (this.currentTrack === track && this.bgmEl && !this.bgmEl.paused) return;
    this.currentTrack = track;
    if (!this.unlocked) return;

    if (!this.bgmEl) {
      this.bgmEl = new Audio();
      this.bgmEl.loop = true;
      this.bgmEl.volume = 0.65;
    }
    const src = `./media/bgm/${encodeURIComponent(track)}.m4a`;
    if (!this.bgmEl.src.endsWith(src.slice(1))) {
      this.bgmEl.src = src;
    }
    this.bgmEl.muted = this.muted;
    if (!this.muted) {
      this.bgmEl.play().catch(() => {
        // Ignore missing audio files or autoplay blocks
      });
    }
  }
}

export const audio = new AudioController();
