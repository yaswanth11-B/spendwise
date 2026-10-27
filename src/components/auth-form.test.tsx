import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

const { refresh, replace, signIn } = vi.hoisted(() => ({
  refresh: vi.fn(),
  replace: vi.fn(),
  signIn: vi.fn(),
}));

vi.mock("next-auth/react", () => ({ signIn }));
vi.mock("next/navigation", () => ({
  useRouter: () => ({ refresh, replace }),
}));
vi.mock("react", async (importOriginal) => {
  const react = await importOriginal<typeof import("react")>();
  return {
    ...react,
    useState: vi.fn((initialValue: unknown) => [initialValue, vi.fn()]),
  };
});

import AuthForm from "@/components/auth-form";

type FormElement = {
  type: unknown;
  props: {
    children?: unknown;
    onSubmit?: (event: unknown) => Promise<void>;
  };
};

function findForm(node: unknown): FormElement | undefined {
  if (Array.isArray(node)) {
    for (const child of node) {
      const form = findForm(child);
      if (form) return form;
    }
    return undefined;
  }
  if (typeof node !== "object" || node === null || !("props" in node)) {
    return undefined;
  }

  const element = node as FormElement;
  if (element.type === "form") return element;
  return findForm(element.props.children);
}

function textContent(node: unknown): string {
  if (typeof node === "string") return node;
  if (Array.isArray(node)) return node.map(textContent).join("");
  if (typeof node !== "object" || node === null || !("props" in node)) return "";
  return textContent((node as FormElement).props.children);
}

describe("registration form completion", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    vi.stubGlobal(
      "FormData",
      class {
        get(name: string) {
          return {
            name: "Taylor Example",
            email: "taylor@example.com",
            password: "StrongPassword123",
          }[name as "name" | "email" | "password"];
        }
      },
    );
  });

  afterEach(() => {
    vi.unstubAllGlobals();
  });

  it.each(["new account", "duplicate-email attempt"])(
    "routes a successful %s response to sign-in without auto-authenticating",
    async () => {
      vi.stubGlobal(
        "fetch",
        vi.fn().mockResolvedValue({
          ok: true,
          status: 201,
          json: async () => ({ success: true }),
        }),
      );
      const form = findForm(AuthForm({ mode: "register" }));
      expect(form?.props.onSubmit).toBeTypeOf("function");

      await form?.props.onSubmit?.({
        preventDefault: vi.fn(),
        currentTarget: {},
      });

      expect(replace).toHaveBeenCalledWith("/login?registered=1");
      expect(refresh).toHaveBeenCalledOnce();
      expect(signIn).not.toHaveBeenCalled();
    },
  );

  it("shows neutral sign-in guidance for the registration confirmation marker", () => {
    expect(
      textContent(AuthForm({ mode: "login", showRegistrationConfirmation: true })),
    ).toContain("Continue by signing in to access SpendWise.");
  });
});
