// The notices for what is bundled into the window. The texts are the projects' own licence files.
import bigShoulders from '../../../assets/licences/big-shoulders-display-ofl.txt?raw';
import hanken from '../../../assets/licences/hanken-grotesk-ofl.txt?raw';
import preact from '../../../node_modules/preact/LICENSE?raw';

export interface Notice {
  name: string;
  licence: string;
  text: string;
}

export const NOTICES: Notice[] = [
  { name: 'Hanken Grotesk (typeface)', licence: 'SIL Open Font Licence 1.1', text: hanken },
  { name: 'Big Shoulders Display (typeface)', licence: 'SIL Open Font Licence 1.1', text: bigShoulders },
  { name: 'Preact (interface library)', licence: 'MIT licence', text: preact },
];
