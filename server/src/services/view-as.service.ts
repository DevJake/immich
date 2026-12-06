import { Injectable } from '@nestjs/common';
import { AuthDto } from 'src/dtos/auth.dto';
import { ViewAsStatusResponseDto } from 'src/dtos/view-as.dto';
import { LoginDetails } from 'src/services/auth.service';
import { BaseService } from 'src/services/base.service';

@Injectable()
export class ViewAsService extends BaseService {
  start(
    _auth: AuthDto,
    _targetUserId: string,
    _loginDetails: LoginDetails,
  ): Promise<{ token: string; returnToken: string; user: { id: string; name: string } }> {
    return Promise.reject(new Error('not implemented'));
  }

  exit(
    _returnToken: string | undefined,
    _viewAsToken: string | undefined,
    _loginDetails: LoginDetails,
  ): Promise<{ restoredToken: string | null }> {
    return Promise.reject(new Error('not implemented'));
  }

  status(_auth: AuthDto): Promise<ViewAsStatusResponseDto> {
    return Promise.reject(new Error('not implemented'));
  }
}
