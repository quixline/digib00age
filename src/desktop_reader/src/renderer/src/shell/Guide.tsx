// Help > User guide, as drawn in the approved mock-up (v2.15 Item 2): a Back button, the topics down the left and one
// topic at a time beside them. The words are in guide-topics.ts.
import { useEffect, useRef, useState } from 'preact/hooks';
import { runs, topicsFor } from './guide-topics.ts';
import type { Block } from './guide-topics.ts';
import './guide.css';

export function Guide({ onBack }: { onBack(): void }) {
  const [at, setAt] = useState(0);
  const article = useRef<HTMLDivElement>(null);
  const [store, setStore] = useState(false);
  useEffect(() => void window.reader.getAppInfo().then((info) => setStore(info.store)), []);
  const topics = topicsFor(store);
  const show = (index: number) => {
    setAt(index);
    if (article.current) article.current.scrollTop = 0;
  };
  const topic = topics[at];
  const before = topics[at - 1];
  const after = topics[at + 1];

  return (
    <section class="guide" aria-labelledby="guide-title">
      <div class="guide-head">
        <button type="button" onClick={onBack}>← Back</button>
        <h1 id="guide-title">User guide</h1>
      </div>
      <div class="guide-body">
        <nav class="guide-topics" aria-label="Guide topics">
          {topics.map((t, index) => (
            <button key={t.key} type="button" aria-current={index === at ? 'true' : undefined} onClick={() => show(index)}>
              {t.name}
            </button>
          ))}
        </nav>
        <div class="guide-article" ref={article} tabIndex={0}>
          <article class="guide-column">
            <h2>{topic.name}</h2>
            <p class="guide-lead">{topic.lead}</p>
            {topic.blocks.map((block, index) => <Part key={`${topic.key}-${index}`} block={block} />)}
            <div class="guide-foot">
              {before ? <button type="button" onClick={() => show(at - 1)}>‹ {before.name}</button> : <span />}
              {after ? <button type="button" onClick={() => show(at + 1)}>{after.name} ›</button> : <span />}
            </div>
          </article>
        </div>
      </div>
    </section>
  );
}

function Part({ block }: { block: Block }) {
  if ('h' in block) return <h3>{block.h}</h3>;
  if ('p' in block) return <p><Line text={block.p} /></p>;
  return (
    <ul>
      {block.ul.map((item) => (
        <li key={item}><Line text={item} /></li>
      ))}
    </ul>
  );
}

function Line({ text }: { text: string }) {
  return (
    <>
      {runs(text).map((run, index) => {
        if (run.kind === 'text') return run.text;
        const Tag = run.kind;
        return <Tag key={index}>{run.text}</Tag>;
      })}
    </>
  );
}
