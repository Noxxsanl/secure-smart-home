// Ma trận quyền theo vai trò trong nhà (CONTRACT_V2 §4.1) và các hàm kiểm tra thuần (không DB).
// Chỉ còn 2 vai trò: OWNER (chủ nhà) và MEMBER (thành viên được mời). Backend là nơi cưỡng chế;
// client chỉ phản chiếu ma trận này để ẩn/hiện nút.
import { HttpError, forbidden } from "../../../shared/errors/http-error";
import type { MemberRole } from "../../../shared/types/domain";
import type { DeviceRow } from "../../devices";
import type { HomeRow } from "./home.types";
import type { HomeAccess, Permission } from "./access.types";

export const ROLE_PERMISSIONS: Readonly<Record<MemberRole, readonly Permission[]>> = {
  OWNER: ["view", "control_device", "rename", "view_automation", "create_automation", "manage_any_rule", "manage_members"],
  // MEMBER dùng nhà như chủ nhà nhưng không quản lý thành viên, không sửa rule của người khác, được rời nhà
  MEMBER: ["view", "control_device", "rename", "view_automation", "create_automation", "leave"],
};

export function roleHasPermission(role: MemberRole, permission: Permission): boolean {
  return ROLE_PERMISSIONS[role].includes(permission);
}

export function hasPermission(access: Pick<HomeAccess, "permissions">, permission: Permission): boolean {
  return access.permissions.includes(permission);
}

/** Thiếu quyền → 403 FORBIDDEN (người gọi đã là thành viên nên nhà "tồn tại" với họ — invariant 6). */
export function assertPermission(access: Pick<HomeAccess, "permissions">, permission: Permission): void {
  if (!hasPermission(access, permission)) throw forbidden(`Missing permission: ${permission}`);
}

/** Nhà bị tạm ngưng vẫn đọc được nhưng không cho ghi/điều khiển → 409 HOME_SUSPENDED. */
export function assertHomeWritable(home: Pick<HomeRow, "status">): void {
  if (home.status === "suspended") throw new HttpError(409, "HOME_SUSPENDED", "Home is suspended");
}

/**
 * `can_control` của CustomerDevice: relay && vai trò có control_device. Mọi thành viên thấy mọi thiết bị
 * của nhà nên không còn lọc theo thiết bị. Không phụ thuộc online (CONTRACT §3).
 */
export function canControlDevice(access: Pick<HomeAccess, "permissions">, device: Pick<DeviceRow, "category">): boolean {
  return device.category === "relay" && hasPermission(access, "control_device");
}

/** Sửa/bật-tắt/xoá rule: OWNER mọi rule; MEMBER chỉ rule do chính mình tạo; rule không rõ người tạo thì không. */
export function canEditRule(access: Pick<HomeAccess, "permissions">, ruleCreatedByUserId: number | null, userId: number): boolean {
  if (hasPermission(access, "manage_any_rule")) return true;
  return hasPermission(access, "create_automation") && ruleCreatedByUserId !== null && ruleCreatedByUserId === userId;
}
