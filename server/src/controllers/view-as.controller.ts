import { Controller, Get, HttpCode, HttpStatus, Param, Post, Req } from '@nestjs/common';
import { ApiTags } from '@nestjs/swagger';
import { Request } from 'express';
import { Endpoint, HistoryBuilder } from 'src/decorators';
import { AuthDto } from 'src/dtos/auth.dto';
import { ViewAsExitResponseDto, ViewAsStartResponseDto, ViewAsStatusResponseDto } from 'src/dtos/view-as.dto';
import { ApiTag, ImmichCookie, Permission } from 'src/enum';
import { Auth, Authenticated, GetLoginDetails } from 'src/middleware/auth.guard';
import { LoginDetails } from 'src/services/auth.service';
import { ViewAsService } from 'src/services/view-as.service';
import { UUIDParamDto } from 'src/validation';

@Controller()
export class ViewAsController {
  constructor(private service: ViewAsService) {}

  @Post('admin/users/:id/view-as')
  @ApiTags(ApiTag.UsersAdmin)
  @Authenticated({ permission: Permission.AdminUserRead, admin: true })
  @HttpCode(HttpStatus.OK)
  @Endpoint({
    summary: 'Start viewing as a user',
    description: 'Start a read-only session as another user. The admin session is kept so it can be restored.',
    history: new HistoryBuilder().added('v3.2.1').beta('v3.2.1'),
  })
  async startViewAs(
    @Auth() auth: AuthDto,
    @Param() { id }: UUIDParamDto,
    @GetLoginDetails() loginDetails: LoginDetails,
  ): Promise<ViewAsStartResponseDto> {
    const { user } = await this.service.start(auth, id, loginDetails);
    return { user };
  }

  @Post('view-as/exit')
  @ApiTags(ApiTag.Users)
  @Authenticated({ public: true })
  @HttpCode(HttpStatus.OK)
  @Endpoint({
    summary: 'Stop viewing as a user',
    description: 'End the view-as session and restore the admin session when possible.',
    history: new HistoryBuilder().added('v3.2.1').beta('v3.2.1'),
  })
  async exitViewAs(
    @Req() request: Request,
    @GetLoginDetails() loginDetails: LoginDetails,
  ): Promise<ViewAsExitResponseDto> {
    const cookies = (request.cookies ?? {}) as Record<string, string | undefined>;
    const { restoredToken } = await this.service.exit(
      cookies[ImmichCookie.ViewAsReturn],
      cookies[ImmichCookie.AccessToken],
      loginDetails,
    );
    return { restored: restoredToken !== null };
  }

  @Get('view-as/status')
  @ApiTags(ApiTag.Users)
  @Authenticated({ permission: Permission.UserRead })
  @Endpoint({
    summary: 'Get view-as status',
    description: 'Report whether the current session is viewing as another user.',
    history: new HistoryBuilder().added('v3.2.1').beta('v3.2.1'),
  })
  getViewAsStatus(@Auth() auth: AuthDto): Promise<ViewAsStatusResponseDto> {
    return this.service.status(auth);
  }
}
