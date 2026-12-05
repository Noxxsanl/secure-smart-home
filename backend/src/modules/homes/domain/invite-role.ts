// Kiểm trường `role` của POST /homes/:homeId/members/invite (hàm thuần, không DB).
// Chỉ còn một vai trò mời được là MEMBER. Trường này tuỳ chọn để client mới không phải gửi, nhưng nếu client cũ
// vẫn gửi GUEST/CONTROLLER/VIEWER thì từ chối rõ ràng (400) thay vì âm thầm biến thành thành viên toàn quyền.
import { HttpError } from "../../../shared/errors/http-error";
import type { MemberRole } from "../../../shared/types/domain";
import { INVITE_ROLE } from "./member.types";

export function parseInviteRole(value: unknown): MemberRole {
  if (value === undefined || value === INVITE_ROLE) return INVITE_ROLE;
  throw new HttpError(400, "INVALID_INPUT", `role must be ${INVITE_ROLE}`);
}
