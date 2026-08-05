"use client";

import { useEffect, useState } from "react";
import { Ps1Prompt } from "./Ps1Prompt";

const THINKING_WORDS = [
  "Pondering",
  "Noodling",
  "Ruminating",
  "Percolating",
  "Contemplating",
  "Synthesizing",
  "Cogitating",
  "Deliberating",
  "Puzzling",
  "Mulling",
  "Marinating",
  "Untangling",
  "Parsing",
  "Divining",
  "Reticulating",
];

function randomWord(exclude?: string): string {
  if (THINKING_WORDS.length <= 1) return THINKING_WORDS[0];
  let word: string;
  do {
    word = THINKING_WORDS[Math.floor(Math.random() * THINKING_WORDS.length)];
  } while (word === exclude);
  return word;
}

export function ThinkingIndicator() {
  const [word, setWord] = useState(() => randomWord());
  const [dotCount, setDotCount] = useState(1);

  useEffect(() => {
    const wordId = setInterval(() => setWord((prev) => randomWord(prev)), 1600);
    const dotId = setInterval(() => setDotCount((d) => (d % 3) + 1), 400);
    return () => {
      clearInterval(wordId);
      clearInterval(dotId);
    };
  }, []);

  return (
    <div className="term-line thinking">
      <Ps1Prompt as="bot" />{" "}
      <span key={word} className="thinking-word">
        {word}
      </span>
      <span className="thinking-dots">{".".repeat(dotCount)}</span>
    </div>
  );
}
