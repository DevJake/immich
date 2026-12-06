import { Injectable } from '@nestjs/common';
import { AuthDto } from 'src/dtos/auth.dto';
import { ViewAsStatusResponseDto } from 'src/dtos/view-as.dto';
import { LoginDetails } from 'src/services/auth.service';
import { BaseService } from 'src/services/base.service';

@Injectable()
export class ViewAsService extends BaseService {
  async start(
    _auth: AuthDto,
    _targetUserId: string,
    _loginDetails: LoginDetails,
  ): Promise<{ token: string; returnToken: string; user: { id: string; name: string } }> {
    throw new Error('not implemented');
  }

  async exit(
    _returnToken: string | undefined,
    _viewAsToken: string | undefined,
    _loginDetails: LoginDetails,
  ): Promise<{ restoredToken: string | null }> {
    throw new Error('not implemented');
  }

  async status(_auth: AuthDto): Promise<ViewAsStatusResponseDto> {
    throw new Error('not implemented');
  }
}
