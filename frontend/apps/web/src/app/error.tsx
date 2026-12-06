"use client";

import { ErrorView } from "@shh/ui";
import { useHomePath } from "@/widgets/useHomePath";

export default function ErrorPage({
  error,
  reset,
}: {
  error: Error & { digest?: string };
  reset: () => void;
}) {
  return <ErrorView error={error} reset={reset} homeHref={useHomePath()} />;
}
