export function Ps1Prompt({ as }: { as: "you" | "bot" }) {
  return (
    <span className={`ps1${as === "bot" ? " ps1--bot" : ""}`}>
      <span className="ps1-user">{as}</span>
      <span className="ps1-sep">@</span>
      <span className="ps1-host">guarded-agentic-chatbot</span>
      <span className="ps1-sep">:</span>
      <span className="ps1-path">~</span>
      <span className="ps1-dollar">$</span>
    </span>
  );
}
