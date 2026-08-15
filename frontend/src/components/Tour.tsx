"use client";

import { useState } from "react";
import { Coachmark, type TourStep } from "./Coachmark";

export function Tour({ steps, onClose }: { steps: TourStep[]; onClose: () => void }) {
  const [index, setIndex] = useState(0);

  function next() {
    if (index === steps.length - 1) {
      onClose();
      return;
    }
    setIndex((i) => i + 1);
  }

  return (
    <Coachmark
      step={steps[index]}
      stepIndex={index}
      totalSteps={steps.length}
      onNext={next}
      onBack={() => setIndex((i) => Math.max(0, i - 1))}
      onClose={onClose}
    />
  );
}
