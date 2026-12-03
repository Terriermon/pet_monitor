import { renderToStaticMarkup } from 'react-dom/server';
import { expect, it } from 'vitest';
import { App } from './App';
it('opens on a labeled login form without a media player', () => {
  const html = renderToStaticMarkup(<App />);
  expect(html).toContain('登录通话台');
  expect(html).toContain('autoComplete="username"');
  expect(html).not.toContain('<video');
});
