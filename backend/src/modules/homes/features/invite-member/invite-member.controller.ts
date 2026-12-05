// POST /homes/:homeId/members/invite (portal + mobile). Body { email, name }; `role` tuỳ chọn, nếu có phải là
// "MEMBER"; `expires_at` / `device_ids` của mô hình cũ (GUEST) bị bỏ qua.
import type { Request, Response } from "express";
import { requestMeta } from "../../../../core/http/request-meta";
import { parseIdParam, requireEmail, requireString } from "../../../../shared/validation/validate";
import { getAuth } from "../../../../core/auth/auth-context";
import { parseInviteRole } from "../../domain/invite-role";
import { inviteMember } from "./invite-member.handler";

export async function inviteMemberController(req: Request, res: Response): Promise<void> {
  const body = (req.body ?? {}) as Record<string, unknown>;
  const member = await inviteMember(
    getAuth(req),
    parseIdParam(req.params.homeId),
    {
      email: requireEmail(body.email),
      name: requireString(body.name, "name", { max: 128 }),
      role: parseInviteRole(body.role),
    },
    requestMeta(req)
  );
  res.status(201).json(member);
}
