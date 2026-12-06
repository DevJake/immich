import { Controller, Get, HttpCode, HttpStatus, Param, Post, Req, Res } from '@nestjs/common';
import { ApiTags } from '@nestjs/swagger';
import { parse } from 'cookie';
import { Request, Response } from 'express';
import { Duration } from 'luxon';
import { Endpoint, HistoryBuilder } from 'src/decorators';
import { AuthDto } from 'src/dtos/auth.dto';
import { ViewAsExitResponseDto, ViewAsStartResponseDto, ViewAsStatusResponseDto } from 'src/dtos/view-as.dto';
import { ApiTag, AuthType, ImmichCookie, Permission } from 'src/enum';
import { Auth, Authenticated, GetLoginDetails } from 'src/middleware/auth.guard';
import { LoginDetails } from 'src/services/auth.service';
import { ViewAsService } from 'src/services/view-as.service';
import { respondWithCookie, respondWithoutCookie } from 'src/utils/response';
import { VIEW_AS_EXIT_PATH, VIEW_AS_TTL_MINUTES } from 'src/utils/view-as';
import { UUIDParamDto } from 'src/validation';

type CookieJar = Record<string, string | undefined>;

const getCookies = (request: Request): CookieJar => parse(request.headers.cookie ?? '');

const getBearerToken = (request: Request) => {
  const [type, token] = (request.headers.authorization ?? '').split(' ', 2);
  return type.toLowerCase() === 'bearer' ? token : undefined;
};

const returnCookieOptions = (isSecure: boolean) => ({
  path: VIEW_AS_EXIT_PATH,
  sameSite: 'lax' as const,
  httpOnly: true,
  secure: isSecure,
});

const signedInCookies = (token: string) => [
  { key: ImmichCookie.AccessToken, value: token },
  { key: ImmichCookie.AuthType, value: AuthType.Password },
  { key: ImmichCookie.IsAuthenticated, value: 'true' },
];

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
    @Req() request: Request,
    @Res({ passthrough: true }) res: Response,
  ): Promise<ViewAsStartResponseDto> {
    const currentToken = getCookies(request)[ImmichCookie.AccessToken] ?? getBearerToken(request);
    const { token, returnToken, user } = await this.service.start(auth, id, loginDetails, currentToken);

    res.cookie(ImmichCookie.ViewAsReturn, returnToken, {
      ...returnCookieOptions(loginDetails.isSecure),
      maxAge: Duration.fromObject({ minutes: VIEW_AS_TTL_MINUTES }).toMillis(),
    });

    return respondWithCookie(res, { user }, { isSecure: loginDetails.isSecure, values: signedInCookies(token) });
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
    @Res({ passthrough: true }) res: Response,
    @GetLoginDetails() loginDetails: LoginDetails,
  ): Promise<ViewAsExitResponseDto> {
    const cookies = getCookies(request);
    const { restoredToken } = await this.service.exit(
      cookies[ImmichCookie.ViewAsReturn],
      cookies[ImmichCookie.AccessToken],
      loginDetails,
    );

    res.setHeader('Clear-Site-Data', '"cache"');
    res.clearCookie(ImmichCookie.ViewAsReturn, returnCookieOptions(loginDetails.isSecure));

    if (restoredToken === null) {
      return respondWithoutCookie(res, { restored: false }, [
        ImmichCookie.AccessToken,
        ImmichCookie.AuthType,
        ImmichCookie.IsAuthenticated,
      ]);
    }

    return respondWithCookie(
      res,
      { restored: true },
      { isSecure: loginDetails.isSecure, values: signedInCookies(restoredToken) },
    );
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
