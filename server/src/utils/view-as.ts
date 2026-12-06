export const VIEW_AS_TTL_MINUTES = 60;
export const VIEW_AS_READ_ONLY = 'view_as_read_only';

export const isViewAsAllowedRequest = (method: string, path: string): boolean => {
  throw new Error(`not implemented: ${method} ${path}`);
};
