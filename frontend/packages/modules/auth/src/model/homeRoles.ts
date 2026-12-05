import type { MemberRole } from "@shh/api-client/portal";

export const MEMBER_ROLE_LABELS: Record<MemberRole, string> = {
  OWNER: "Chủ nhà",
  MEMBER: "Thành viên",
};

// Để khách hiểu mỗi vai trò làm được gì trước khi mời.
export const ROLE_HINTS: Record<MemberRole, string> = {
  OWNER: "Toàn quyền: điều khiển, tự động hoá, quản lý thành viên.",
  MEMBER: "Xem và điều khiển mọi thiết bị, đổi tên, tạo quy tắc tự động hoá và hẹn giờ. Không mời hay xoá thành viên, không sửa quy tắc của người khác.",
};

// Ma trận quyền trong nhà (hợp đồng 2 role OWNER/MEMBER). Backend mới là nơi
// kiểm tra thật — client chỉ dùng để ẩn/khoá nút. Quyền điều khiển từng thiết bị
// lấy từ `device.can_control`; quyền sửa/xoá từng quy tắc lấy từ
// `rule.can_edit` / `rule.can_delete`.
export type HomePermissions = {
  isOwner: boolean;
  /** Mời, xoá thành viên (chỉ chủ nhà). */
  canManageMembers: boolean;
  /** Tự rời khỏi nhà (thành viên; chủ nhà thì không). */
  canLeave: boolean;
};

export function permissionsFor(role: MemberRole): HomePermissions {
  const isOwner = role === "OWNER";
  return {
    isOwner,
    canManageMembers: isOwner,
    canLeave: !isOwner,
  };
}
