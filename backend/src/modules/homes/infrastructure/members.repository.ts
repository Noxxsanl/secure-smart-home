// SQL thành viên & lời mời trên bảng của module (smart_home_members).
// Lời mời đang chờ = user_id NULL + invite_email (hết hạn theo invite_expires_at); thành viên hiệu lực = user_id đã gán.
// Truy vấn kèm tên/email (JOIN users/customers) nằm ở members.read-model.ts.
import { queryOne, runSql, type Queryable } from "../../../infrastructure/database/db";
import type { MemberRole } from "../../../shared/types/domain";

// Email so bằng LOWER(col) = LOWER(?) vì PostgreSQL phân biệt hoa/thường (khớp unique index LOWER(email)).

export interface NewInvite {
  homeId: number;
  email: string;
  name: string;
  role: MemberRole;
  invitedBy: number;
  inviteExpiresAt: Date;
}

export async function insertInvite(invite: NewInvite, db?: Queryable): Promise<number> {
  const result = await runSql(
    `INSERT INTO smart_home_members
       (home_id, user_id, member_role, display_name, invite_email, invite_expires_at, invited_by)
     VALUES (?, NULL, ?, ?, ?, ?, ?)
     RETURNING id`,
    [invite.homeId, invite.role, invite.name, invite.email, invite.inviteExpiresAt, invite.invitedBy],
    db
  );
  return result.insertId;
}

export async function deleteMember(db: Queryable, memberId: number): Promise<void> {
  await runSql("DELETE FROM smart_home_members WHERE id = ?", [memberId], db);
}

export interface PendingInviteRow {
  id: number;
  home_id: number;
  member_role: MemberRole;
}

/** Khoá (FOR UPDATE) lời mời đang chờ của đúng email; null nếu không phải của tôi / hết hạn. */
export async function lockInviteForEmail(db: Queryable, inviteId: number, email: string): Promise<PendingInviteRow | null> {
  return queryOne<PendingInviteRow>(
    `SELECT id, home_id, member_role
       FROM smart_home_members
      WHERE id = ? AND user_id IS NULL AND LOWER(invite_email) = LOWER(?) AND invite_expires_at > NOW()
      FOR UPDATE`,
    [inviteId, email],
    db
  );
}

export async function activateInvite(db: Queryable, memberId: number, userId: number): Promise<void> {
  await runSql(
    `UPDATE smart_home_members
        SET user_id = ?, accepted_at = NOW(), invite_email = NULL, invite_expires_at = NULL
      WHERE id = ? AND user_id IS NULL`,
    [userId, memberId],
    db
  );
}

export async function hasEffectiveMembership(db: Queryable, homeId: number, userId: number): Promise<boolean> {
  const row = await queryOne<{ id: number }>(
    "SELECT id FROM smart_home_members WHERE home_id = ? AND user_id = ?",
    [homeId, userId],
    db
  );
  return row !== null;
}

export async function deleteInviteForEmail(inviteId: number, email: string): Promise<{ home_id: number } | null> {
  const row = await queryOne<{ home_id: number }>(
    "SELECT home_id FROM smart_home_members WHERE id = ? AND user_id IS NULL AND LOWER(invite_email) = LOWER(?)",
    [inviteId, email]
  );
  if (!row) return null;
  await runSql("DELETE FROM smart_home_members WHERE id = ? AND user_id IS NULL", [inviteId]);
  return row;
}
