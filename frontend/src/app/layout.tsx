import type { Metadata } from "next";
import { Iceland } from "next/font/google";
import "./globals.css";

const iceland = Iceland({
  weight: "400",
  subsets: ["latin"],
  variable: "--font-iceland",
});

export const metadata: Metadata = {
  title: "guarded-agentic-chatbot :: terminal",
  description: "Terminal-styled test console for the guarded-agentic-chatbot WebSocket API.",
};

export default function RootLayout({ children }: { children: React.ReactNode }) {
  return (
    <html lang="en">
      <body className={iceland.variable}>{children}</body>
    </html>
  );
}
