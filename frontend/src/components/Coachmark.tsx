"use client";

import { useEffect, useState } from "react";

const PADDING = 6;
const GAP = 14;
const TOOLTIP_WIDTH = 280;
const EDGE_MARGIN = 16;

export interface TourStep {
  /** CSS selector for a data-tour attribute, e.g. '[data-tour="local-button"]'. */
  target: string;
  title: string;
  body: string;
}

function useTargetRect(selector: string): DOMRect | null {
  const [rect, setRect] = useState<DOMRect | null>(null);

  useEffect(() => {
    function update() {
      const el = document.querySelector(selector);
      setRect(el ? el.getBoundingClientRect() : null);
    }
    update();
    window.addEventListener("resize", update);
    return () => window.removeEventListener("resize", update);
  }, [selector]);

  return rect;
}

export function Coachmark({
  step,
  stepIndex,
  totalSteps,
  onNext,
  onBack,
  onClose,
}: {
  step: TourStep;
  stepIndex: number;
  totalSteps: number;
  onNext: () => void;
  onBack: () => void;
  onClose: () => void;
}) {
  const rect = useTargetRect(step.target);

  useEffect(() => {
    function onKeyDown(e: KeyboardEvent) {
      if (e.key === "Escape") onClose();
      else if (e.key === "ArrowRight") onNext();
      else if (e.key === "ArrowLeft" && stepIndex > 0) onBack();
    }
    window.addEventListener("keydown", onKeyDown);
    return () => window.removeEventListener("keydown", onKeyDown);
  }, [onClose, onNext, onBack, stepIndex]);

  // The target isn't mounted (wrong screen for this step, or not rendered yet) - skip ahead
  // rather than showing a coach mark pointing at nothing.
  useEffect(() => {
    if (rect === null && document.querySelector(step.target) === null) {
      const id = setTimeout(onNext, 0);
      return () => clearTimeout(id);
    }
  }, [rect, step.target, onNext]);

  if (!rect) return null;

  const isLast = stepIndex === totalSteps - 1;

  const highlightTop = rect.top - PADDING;
  const highlightLeft = rect.left - PADDING;
  const highlightWidth = rect.width + PADDING * 2;
  const highlightHeight = rect.height + PADDING * 2;

  const placeBelow = rect.top < window.innerHeight / 2;
  const centerX = rect.left + rect.width / 2;
  const tooltipLeft = Math.min(
    Math.max(centerX - TOOLTIP_WIDTH / 2, EDGE_MARGIN),
    window.innerWidth - TOOLTIP_WIDTH - EDGE_MARGIN
  );
  const arrowLeft = Math.min(Math.max(centerX - tooltipLeft, EDGE_MARGIN), TOOLTIP_WIDTH - EDGE_MARGIN);

  return (
    <div className="coachmark-layer">
      <div
        className="coachmark-dim"
        style={{ top: 0, left: 0, right: 0, height: Math.max(highlightTop, 0) }}
      />
      <div
        className="coachmark-dim"
        style={{ top: Math.min(highlightTop + highlightHeight, window.innerHeight), left: 0, right: 0, bottom: 0 }}
      />
      <div
        className="coachmark-dim"
        style={{ top: highlightTop, left: 0, width: Math.max(highlightLeft, 0), height: highlightHeight }}
      />
      <div
        className="coachmark-dim"
        style={{ top: highlightTop, left: Math.min(highlightLeft + highlightWidth, window.innerWidth), right: 0, height: highlightHeight }}
      />

      <div
        className="coachmark-highlight"
        style={{ top: highlightTop, left: highlightLeft, width: highlightWidth, height: highlightHeight }}
      />

      <div
        className={`coachmark-tooltip${placeBelow ? " coachmark-tooltip--below" : " coachmark-tooltip--above"}`}
        style={
          placeBelow
            ? { top: highlightTop + highlightHeight + GAP, left: tooltipLeft, width: TOOLTIP_WIDTH }
            : { bottom: window.innerHeight - highlightTop + GAP, left: tooltipLeft, width: TOOLTIP_WIDTH }
        }
      >
        <div
          className={`coachmark-arrow${placeBelow ? " coachmark-arrow--up" : " coachmark-arrow--down"}`}
          style={{ left: arrowLeft }}
        />
        <div className="term-line term-line--system onboarding-step-label">
          {stepIndex + 1} / {totalSteps}
        </div>
        <div className="term-line onboarding-title">{step.title}</div>
        <div className="term-line onboarding-body">{step.body}</div>
        <div className="onboarding-controls">
          <button type="button" className="term-btn" onClick={onClose}>
            skip
          </button>
          <div className="onboarding-nav">
            {stepIndex > 0 ? (
              <button type="button" className="term-btn" onClick={onBack}>
                back
              </button>
            ) : null}
            <button type="button" className="term-btn term-btn--callout" onClick={onNext}>
              {isLast ? "done" : "next"}
            </button>
          </div>
        </div>
      </div>
    </div>
  );
}
