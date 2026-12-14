import { render } from 'preact';
import { App } from './App.tsx';
import './theme.css';
import './style.css';
import '../../../../design/components.css';

render(<App />, document.getElementById('app')!);
