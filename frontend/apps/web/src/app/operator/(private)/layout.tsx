import { AuthGuard } from "@shh/auth";
import { ToastProvider } from "@shh/ui";
import ConsoleShell from "@/widgets/ConsoleShell";

export default function PrivateLayout({ children }: { children: React.ReactNode }) {
  return (
    <AuthGuard>
      <ToastProvider>
        <ConsoleShell role="operator">{children}</ConsoleShell>
      </ToastProvider>
    </AuthGuard>
  );
}
