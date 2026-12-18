/**
 * 统一错误模型：区分可展示文案、技术细节与是否可重试。
 * 服务层只负责抛出它，用户提示与日志由 ErrorCenter 统一处理。
 */
export class AppError extends Error {
  /** 稳定的错误标识：AUTH_INVALID_CREDENTIALS / NETWORK_TIMEOUT / DB_CONSTRAINT ... */
  code: string;
  /** 可直接展示给用户的中文文案 */
  userMessage: string;
  /** 只进日志的技术细节（含原始 HTTP/服务端信息） */
  technicalMessage: string;
  /** 是否适合给用户“重试”入口 */
  retryable: boolean;

  constructor(code: string, userMessage: string, technicalMessage: string = '', retryable: boolean = false) {
    super(userMessage);
    this.name = 'AppError';
    this.code = code;
    this.userMessage = userMessage;
    this.technicalMessage = technicalMessage.length > 0 ? technicalMessage : userMessage;
    this.retryable = retryable;
  }
}
