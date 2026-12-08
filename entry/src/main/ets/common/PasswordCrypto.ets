import { huks } from '@kit.UniversalKeystoreKit';
import { util } from '@kit.ArkTS';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';

/** HUKS 密钥别名（应用内唯一即可，不导出密钥材料） */
const KEY_ALIAS: string = 'jmcomic_pwd_key_v1';

/** 密文存储值前缀：v1:<base64(iv)>:<base64(密文+GCM tag)>；无前缀 = 旧版明文（兼容读取） */
const SCHEME_PREFIX: string = 'v1:';

/** GCM 推荐 nonce 长度（字节） */
const IV_LEN: number = 12;

/**
 * 密码静态加密：HUKS 硬件密钥库内的 AES-256-GCM。
 *
 * - 密钥只存在于设备安全区内（HUKS_TAG 不带 EXPORTABLE，不可导出）
 * - 每次加密随机 12 字节 nonce，密文与 tag 一并落库
 * - 存储格式带 v1: 方案前缀；读回时无前缀按旧版明文兼容
 * - 任何加解密失败都不阻断登录：加密失败降级存明文（与历史行为一致），
 *   解密失败按「未保存密码」处理（如密钥被系统清除，无法恢复）
 */
export class PasswordCrypto {
  private static instance: PasswordCrypto | null = null;
  private readyPromise: Promise<void> | null = null;

  static getInstance(): PasswordCrypto {
    if (PasswordCrypto.instance === null) {
      PasswordCrypto.instance = new PasswordCrypto();
    }
    return PasswordCrypto.instance;
  }

  /** 确保密钥存在（幂等；失败向外抛，由调用方决定降级路径） */
  private ensureKey(): Promise<void> {
    if (this.readyPromise === null) {
      this.readyPromise = this.createKeyIfNeeded();
    }
    return this.readyPromise;
  }

  private async createKeyIfNeeded(): Promise<void> {
    let options: huks.HuksOptions = {
      properties: PasswordCrypto.keyProperties(huks.HuksKeyPurpose.HUKS_KEY_PURPOSE_ENCRYPT |
        huks.HuksKeyPurpose.HUKS_KEY_PURPOSE_DECRYPT),
      inData: new Uint8Array(0)
    };
    let exists: boolean = await huks.isKeyItemExist(KEY_ALIAS, options);
    if (!exists) {
      await huks.generateKeyItem(KEY_ALIAS, options);
      console.info('[PasswordCrypto] HUKS key created');
    }
  }

  /** 密钥/会话共用的算法参数（不含 nonce） */
  private static keyProperties(purpose: number): Array<huks.HuksParam> {
    return [
      { tag: huks.HuksTag.HUKS_TAG_ALGORITHM, value: huks.HuksKeyAlg.HUKS_ALG_AES },
      { tag: huks.HuksTag.HUKS_TAG_KEY_SIZE, value: huks.HuksKeySize.HUKS_AES_KEY_SIZE_256 },
      { tag: huks.HuksTag.HUKS_TAG_PURPOSE, value: purpose },
      { tag: huks.HuksTag.HUKS_TAG_PADDING, value: huks.HuksKeyPadding.HUKS_PADDING_NONE },
      { tag: huks.HuksTag.HUKS_TAG_BLOCK_MODE, value: huks.HuksCipherMode.HUKS_MODE_GCM }
    ] as Array<huks.HuksParam>;
  }

  /**
   * 加密明文密码。
   * @returns `v1:<base64(iv)>:<base64(密文+tag)>`；HUKS 不可用时返回原文（降级存明文，不阻断登录）
   */
  async encrypt(plain: string): Promise<string> {
    if (plain.length === 0) {
      return '';
    }
    try {
      await this.ensureKey();
      let iv: Uint8Array = cryptoFramework.createRandom().generateRandomSync(IV_LEN).data;
      let plainBytes: Uint8Array = new util.TextEncoder().encodeInto(plain);
      let properties: Array<huks.HuksParam> = PasswordCrypto.keyProperties(
        huks.HuksKeyPurpose.HUKS_KEY_PURPOSE_ENCRYPT);
      properties.push({ tag: huks.HuksTag.HUKS_TAG_NONCE, value: iv } as huks.HuksParam);
      let options: huks.HuksOptions = { properties: properties, inData: plainBytes };
      let session: huks.HuksSessionHandle = await huks.initSession(KEY_ALIAS, options);
      let result: huks.HuksReturnResult = await huks.finishSession(session.handle, options);
      let out: Uint8Array = result.outData ?? new Uint8Array(0);
      let b64: util.Base64Helper = new util.Base64Helper();
      return `${SCHEME_PREFIX}${b64.encodeToStringSync(iv)}:${b64.encodeToStringSync(out)}`;
    } catch (err) {
      console.error('[PasswordCrypto] encrypt failed, fallback to plaintext:', JSON.stringify(err));
      return plain;
    }
  }

  /**
   * 解密存储值。
   * @returns 明文密码；无 v1: 前缀的旧版明文原样返回；解密失败返回空串（按未保存密码处理）
   */
  async decrypt(stored: string): Promise<string> {
    if (stored.length === 0 || !stored.startsWith(SCHEME_PREFIX)) {
      return stored;
    }
    try {
      await this.ensureKey();
      let body: string = stored.substring(SCHEME_PREFIX.length);
      let sep: number = body.indexOf(':');
      if (sep <= 0 || sep === body.length - 1) {
        throw new Error('bad ciphertext format');
      }
      let b64: util.Base64Helper = new util.Base64Helper();
      let iv: Uint8Array = b64.decodeSync(body.substring(0, sep));
      let data: Uint8Array = b64.decodeSync(body.substring(sep + 1));
      let properties: Array<huks.HuksParam> = PasswordCrypto.keyProperties(
        huks.HuksKeyPurpose.HUKS_KEY_PURPOSE_DECRYPT);
      properties.push({ tag: huks.HuksTag.HUKS_TAG_NONCE, value: iv } as huks.HuksParam);
      let options: huks.HuksOptions = { properties: properties, inData: data };
      let session: huks.HuksSessionHandle = await huks.initSession(KEY_ALIAS, options);
      let result: huks.HuksReturnResult = await huks.finishSession(session.handle, options);
      let out: Uint8Array = result.outData ?? new Uint8Array(0);
      return new util.TextDecoder().decodeToString(out);
    } catch (err) {
      console.error('[PasswordCrypto] decrypt failed:', JSON.stringify(err));
      return '';
    }
  }
}
