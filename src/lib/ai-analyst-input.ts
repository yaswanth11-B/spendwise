export function validateAnalystQuestion(value: string) {
  const question = value.trim();
  if (!question) return { question, error: "Enter a question to continue." };
  if (question.length > 500) {
    return { question, error: "Keep your question under 500 characters." };
  }
  return { question, error: "" };
}
