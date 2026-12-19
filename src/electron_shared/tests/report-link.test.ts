// The report-a-problem link (v2.14 Item 11): the contact form, carrying the app, version and platform.
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { platformName, reportLink } from '../report-link.ts';

test('the link is the website contact form with the app, version and platform in it', () => {
  const url = new URL(reportLink('desktop-reader', '1.1.0', 'win32'));
  assert.equal(url.origin + url.pathname, 'https://digib00age.cc/');
  assert.equal(url.hash, '#contact');
  assert.equal(url.searchParams.get('app'), 'desktop-reader');
  assert.equal(url.searchParams.get('version'), '1.1.0');
  assert.equal(url.searchParams.get('platform'), 'windows');
});

test('the launcher names itself', () => {
  assert.equal(new URL(reportLink('reader-launcher', '1.1.0', 'linux')).searchParams.get('app'), 'reader-launcher');
});

test('platforms are given in plain words', () => {
  assert.equal(platformName('win32'), 'windows');
  assert.equal(platformName('darwin'), 'macos');
  assert.equal(platformName('linux'), 'linux');
});

test('nothing but the three facts is in the link', () => {
  const url = new URL(reportLink('desktop-reader', '1.1.0', 'linux'));
  assert.deepEqual([...url.searchParams.keys()].sort(), ['app', 'platform', 'version']);
});
