// The "Report a problem or send feedback" link: the website's contact form, with the app, its version and the
// platform in the address so the form can fill them in (the website reads them: v2.15 Item 3). Nothing is sent.

export type ReportApp = 'desktop-reader' | 'reader-launcher';

const CONTACT = 'https://digib00age.cc/';

/** The platform in plain words: what `process.platform` calls win32 and darwin, the form calls windows and macos. */
export function platformName(platform: string): string {
  if (platform === 'win32') return 'windows';
  if (platform === 'darwin') return 'macos';
  return platform;
}

export function reportLink(app: ReportApp, version: string, platform: string): string {
  const query = new URLSearchParams({ app, version, platform: platformName(platform) });
  return `${CONTACT}?${query.toString()}#contact`;
}
