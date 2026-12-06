"use client";

import { NotificationBell, ShellFrame } from "@shh/ui";
import { ROLE_LABELS, useAuth } from "@shh/auth";
import { useNotifications } from "@shh/notifications";
import { useConsoleBadges } from "@shh/stats";
import { NAV_SECTIONS as ADMIN_NAV, ROUTE_LABELS as ADMIN_LABELS } from "@/config/nav/admin";
import { NAV_SECTIONS as OPERATOR_NAV, ROUTE_LABELS as OPERATOR_LABELS } from "@/config/nav/operator";
import { ADMIN, OPERATOR } from "@/config/portals";

// Khung console dùng chung cho Admin và Operator: sidebar theo menu của role, huy hiệu (@shh/stats),
// chuông thông báo (@shh/notifications). Menu chứa component icon (hàm) nên phải chọn trong client component,
// không truyền từ layout (server) xuống được — vì vậy nhận `role` thay vì nhận menu.
const CONSOLES = {
  admin: { portal: ADMIN, sections: ADMIN_NAV, routeLabels: ADMIN_LABELS },
  operator: { portal: OPERATOR, sections: OPERATOR_NAV, routeLabels: OPERATOR_LABELS },
} as const;

export default function ConsoleShell({ role, children }: { role: keyof typeof CONSOLES; children: React.ReactNode }) {
  const { portal, sections, routeLabels } = CONSOLES[role];
  const { user, logout } = useAuth();
  const { notifications, unreadCount, markRead, markAllRead } = useNotifications();
  const badges = useConsoleBadges(unreadCount);

  return (
    <ShellFrame
      brandName={portal.name}
      sections={sections}
      badges={badges}
      routeLabels={routeLabels}
      account={user ? { displayName: user.display_name, roleLabel: ROLE_LABELS[user.role] } : null}
      onLogout={() => void logout()}
      headerActions={
        <NotificationBell
          notifications={notifications}
          unreadCount={unreadCount}
          onMarkRead={(id) => void markRead(id)}
          onMarkAllRead={() => void markAllRead()}
          viewAllHref="/notifications"
        />
      }
    >
      {children}
    </ShellFrame>
  );
}
