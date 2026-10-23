"use client";

import { useRef, useState, type FormEvent } from "react";
import { validateAnalystQuestion } from "@/lib/ai-analyst-input";

const suggestedQuestions = [
  "Where did most of my spending go this month?",
  "Am I close to exceeding any budgets?",
  "How has my spending changed since last month?",
  "What recurring expenses are due soon?",
];

type Message = {
  id: number;
  role: "user";
  content: string;
};

export default function AiAnalystPanel() {
  const [question, setQuestion] = useState("");
  const [messages, setMessages] = useState<Message[]>([]);
  const [inputError, setInputError] = useState("");
  const inputRef = useRef<HTMLTextAreaElement>(null);

  function submitQuestion(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const result = validateAnalystQuestion(question);
    if (result.error) {
      setInputError(result.error);
      return;
    }

    setMessages((current) => [
      ...current,
      { id: Date.now(), role: "user", content: result.question },
    ]);
    setQuestion("");
    setInputError("");
  }

  function chooseSuggestion(suggestion: string) {
    setQuestion(suggestion);
    setInputError("");
    inputRef.current?.focus();
  }

  return (
    <section className="analyst-section" id="ai-analyst" aria-labelledby="ai-analyst-title">
      <div className="analyst-heading">
        <div>
          <span className="eyebrow">A CLEARER VIEW OF YOUR MONEY</span>
          <h2 id="ai-analyst-title"><span className="analyst-mark" aria-hidden="true">✳</span> AI financial analyst</h2>
          <p>Ask about your spending, budgets, and financial patterns.</p>
        </div>
        <span className="analyst-status"><i /> Not connected</span>
      </div>

      <div className="analyst-panel">
        <div className="analyst-conversation" aria-live="polite" aria-relevant="additions">
          {messages.length === 0 ? (
            <div className="analyst-empty">
              <span className="analyst-empty-mark" aria-hidden="true">✳</span>
              <h3>Your financial picture, explained</h3>
              <p>Questions stay on this page. Analyst answers are unavailable until Gemma is connected.</p>
              <span className="analyst-empty-note">No financial data is shared with Gemma while the connection is unavailable.</span>
            </div>
          ) : (
            <div className="analyst-messages">
              {messages.map((message) => (
                <article className={`analyst-message ${message.role}`} key={message.id}>
                  <span className="message-avatar" aria-hidden="true">YOU</span>
                  <div>
                    <strong>You</strong>
                    <p>{message.content}</p>
                  </div>
                </article>
              ))}
            </div>
          )}
        </div>

        <div className="analyst-connection-note" role="status">
          <strong>Gemma is not connected.</strong>
          <span>Questions stay only in this page and aren’t sent to Gemma. Analysis requires a secure HTTPS connection and a verified API contract.</span>
        </div>

        <div className="analyst-suggestions" aria-label="Suggested questions">
          <span>TRY ASKING</span>
          {suggestedQuestions.map((suggestion) => (
            <button key={suggestion} onClick={() => chooseSuggestion(suggestion)} type="button">
              {suggestion}
            </button>
          ))}
        </div>

        <form className="analyst-composer" onSubmit={submitQuestion}>
          <label className="sr-only" htmlFor="analyst-question">Ask the financial analyst</label>
          <textarea
            id="analyst-question"
            ref={inputRef}
            maxLength={500}
            onChange={(event) => {
              setQuestion(event.target.value);
              setInputError("");
            }}
            placeholder="Ask about your spending or budgets…"
            rows={2}
            value={question}
          />
          <div className="analyst-composer-footer">
            <span className={inputError ? "analyst-input-error" : ""} role={inputError ? "alert" : undefined}>
              {inputError || "Up to 500 characters"}
            </span>
            <button className="primary-action" disabled={!question.trim()} type="submit">
              Keep question <span aria-hidden="true">↗</span>
            </button>
          </div>
        </form>
      </div>
    </section>
  );
}
