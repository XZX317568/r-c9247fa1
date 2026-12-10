import type { CapacitorConfig } from '@capacitor/cli';

const config: CapacitorConfig = {
  appId: 'com.local.pukeygoddess.prototype',
  appName: '酒吧对决',
  webDir: 'dist',
  server: { iosScheme: 'capacitor' },
  ios: { contentInset: 'automatic' },
};

export default config;
