/**
 * Network awareness. "Lite" mode turns on for Data Saver, 2G/3G-class links or very low
 * downlink, and trims decoration + background work (see `html.lite` in css/styles.css).
 */
interface NetInfo extends EventTarget {
  saveData?: boolean;
  effectiveType?: string;
  downlink?: number;
}

const conn = (): NetInfo | undefined => (navigator as Navigator & { connection?: NetInfo }).connection;

export function isLite(): boolean {
  const c = conn();
  if (!c) return false;
  return Boolean(c.saveData) || /^(slow-2g|2g|3g)$/.test(c.effectiveType || '') || (c.downlink !== undefined && c.downlink > 0 && c.downlink < 1.2);
}

export function initNet(onChange?: (lite: boolean) => void): void {
  const apply = () => {
    const lite = isLite();
    document.documentElement.classList.toggle('lite', lite);
    onChange?.(lite);
  };
  apply();
  conn()?.addEventListener('change', apply);
}
