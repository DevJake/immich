import { BadRequestException, ForbiddenException, Injectable } from '@nestjs/common';
import { DateTime } from 'luxon';
import { AuthDto } from 'src/dtos/auth.dto.js';
import { ViewAsStatusResponseDto } from 'src/dtos/view-as.dto.js';
import { SessionRepository } from 'src/repositories/session.repository.js';
import { LoginDetails } from 'src/services/auth.service.js';
import { BaseService } from 'src/services/base.service.js';
import { VIEW_AS_TTL_MINUTES, formatViewAsEnd, formatViewAsStart } from 'src/utils/view-as.js';

type ViewAsSession = NonNullable<Awaited<ReturnType<SessionRepository['getViewAs']>>>;

@Injectable()
export class ViewAsService extends BaseService {
  async start(
    auth: AuthDto,
    targetUserId: string,
    loginDetails: LoginDetails,
    currentToken?: string,
  ): Promise<{ token: string; returnToken: string; user: { id: string; name: string } }> {
    if (!auth.session || auth.apiKey || auth.sharedLink) {
      throw new ForbiddenException('View-as needs a session login');
    }

    if (auth.session.viewAsBy) {
      throw new ForbiddenException('Already viewing as a user');
    }

    if (!auth.user.isAdmin) {
      throw new ForbiddenException('Only admins can view as a user');
    }

    if (targetUserId === auth.user.id) {
      throw new BadRequestException('Cannot view as yourself');
    }

    const target = await this.userRepository.get(targetUserId, { withDeleted: true });
    if (!target || target.deletedAt) {
      throw new BadRequestException('User not found');
    }

    if (target.isAdmin) {
      throw new BadRequestException('Cannot view as an admin');
    }

    const current = currentToken
      ? await this.sessionRepository.getByToken(this.cryptoRepository.hashSha256(currentToken))
      : undefined;
    if (!currentToken || current?.id !== auth.session.id) {
      throw new BadRequestException('View-as needs the current session token');
    }

    const token = this.cryptoRepository.randomBytesAsText(32);
    const expiresAt = DateTime.now().plus({ minutes: VIEW_AS_TTL_MINUTES }).toJSDate();
    const session = await this.sessionRepository.create({
      token: this.cryptoRepository.hashSha256(token),
      parentId: auth.session.id,
      userId: target.id,
      expiresAt,
      pinExpiresAt: expiresAt,
      deviceOS: loginDetails.deviceOS,
      deviceType: loginDetails.deviceType,
      appVersion: loginDetails.appVersion,
    });

    this.logger.log(
      formatViewAsStart({
        adminId: auth.user.id,
        targetId: target.id,
        sessionId: session.id,
        ip: loginDetails.clientIp,
      }),
    );

    return { token, returnToken: currentToken, user: { id: target.id, name: target.name } };
  }

  async exit(
    returnToken: string | undefined,
    accessToken: string | undefined,
    loginDetails: LoginDetails,
    isCrossOrigin = false,
  ): Promise<{ restoredToken: string | null } | undefined> {
    if (isCrossOrigin) {
      throw new ForbiddenException('Cross-origin request blocked');
    }

    const viewAs = accessToken
      ? await this.sessionRepository.getViewAs(this.cryptoRepository.hashSha256(accessToken))
      : undefined;

    if (!returnToken && !viewAs) {
      return;
    }

    if (viewAs) {
      await this.endViewAsSession(viewAs, loginDetails.clientIp);
    }

    const isRestorable = !!returnToken && !!viewAs && (await this.isAdminParent(returnToken, viewAs.parentId));
    return { restoredToken: isRestorable ? returnToken : null };
  }

  async status(auth: AuthDto): Promise<ViewAsStatusResponseDto> {
    const adminId = auth.session?.viewAsBy;
    if (!adminId) {
      return { active: false, user: null, by: null };
    }

    const admin = await this.userRepository.get(adminId, { withDeleted: true });
    return {
      active: true,
      user: { id: auth.user.id, name: auth.user.name },
      by: admin ? { id: admin.id, name: admin.name } : null,
    };
  }

  private async isAdminParent(returnToken: string, parentId: string | null) {
    const admin = await this.sessionRepository.getByToken(this.cryptoRepository.hashSha256(returnToken));
    return !!admin && admin.id === parentId && !!admin.user?.isAdmin && !admin.viewAsBy;
  }

  private async endViewAsSession(session: ViewAsSession, ip: string) {
    await this.sessionRepository.delete(session.id);
    await this.eventRepository.emit('SessionDelete', { sessionId: session.id });
    const isExpired = !!session.expiresAt && session.expiresAt <= new Date();
    this.logger.log(
      formatViewAsEnd({
        adminId: session.viewAsBy,
        targetId: session.userId,
        sessionId: session.id,
        reason: isExpired ? 'expired' : 'exit',
        ip,
      }),
    );
  }
}
