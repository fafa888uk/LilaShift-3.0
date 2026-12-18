// SPDX-License-Identifier: GPL-3.0-only
import BackgroundTasks
import Combine
import Foundation
import SigningEngine
import UserNotifications

func signCopy(_ zh: String, _ en: String) -> String { LilaCopy.localized(zh, en) }

/// User-facing text for a classified profile mismatch. It
/// names the package identifier and the identifier the
/// saved profile is actually bound to, because "profile
/// mismatch" alone gives the user nothing to act on: a
/// random bundle-ID certificate can only sign a package
/// whose identifier was changed to the bound one.
func signingProfileDiagnosisDescription(_ issue: SigningProfileError) -> String {
    let id = issue.componentID
    func list(_ values: [String]) -> String { values.joined(separator: "、") }
    switch issue.diagnosis {
    case .ok:
        return signCopy("\(id) 有可用的描述文件。", "A usable profile exists for \(id).")
    case .noProfiles:
        return signCopy("无法签名安装 \(id)：本机还没有保存任何描述文件。请先在签名资料区导入与该包名匹配的描述文件（或通配描述文件），或登录 Apple ID 申请。未安装任何应用。",
                        "Cannot sign \(id): no profile is saved on this device. Import a profile matching this identifier (or a wildcard profile), or sign in with an Apple ID. Nothing was installed.")
    case .identifierMismatch(let available):
        // hubText + NetworkHub catalog so the Traditional
        // wording is a reviewed entry, not a transform.
        return String(format: hubText(
            "无法按原包名签名安装：证书的描述文件绑定包名 %@，与 IPA 包名 %@ 不一致。开启下方「改包名重签」可把包名改成证书绑定包名再安装（扩展同步改名，且每个扩展都要有自己的描述文件）；或换与 %@ 匹配的描述文件或通配描述文件。未安装任何应用。",
            "Cannot sign under the original identifier: the certificate's profile is bound to %@, which does not match the IPA identifier %@. Turn on Rename bundle ID when signing below to rename the package to the bound identifier and install it (extensions are renamed too, and each extension needs its own profile), or use a profile matching %@ or a wildcard profile. Nothing was installed."),
            list(available), id, id)
    case .certificateMismatch(let matching):
        return signCopy("无法签名安装 \(id)：已有绑定该包名的描述文件（\(list(matching))），但导入的证书不在描述文件内。请导入与该描述文件配套的 .p12 证书，或换一套证书与描述文件。未安装任何应用。",
                        "Cannot sign \(id): a profile for this identifier exists (\(list(matching))) but the imported certificate is not inside it. Import the .p12 that belongs with that profile, or use another certificate and profile set. Nothing was installed.")
    case .identifierAndCertificateMismatch(let available):
        return signCopy("无法签名安装：已保存的描述文件绑定包名 \(list(available))，与 IPA 包名 \(id) 不一致，且导入的证书也不在这些描述文件内。请换一套与 \(id) 匹配（或通配）的证书与描述文件。未安装任何应用。",
                        "Cannot sign: the saved profiles are bound to \(list(available)), not the IPA identifier \(id), and the imported certificate is not inside them either. Use a certificate and profile set matching \(id) (or a wildcard set). Nothing was installed.")
    case .expired(let matching):
        return signCopy("无法签名安装 \(id)：绑定该包名的描述文件（\(list(matching))）已过期。请换未过期的描述文件，或登录 Apple ID 重新申请。未安装任何应用。",
                        "Cannot sign \(id): the profile for this identifier (\(list(matching))) has expired. Use an unexpired profile, or sign in with an Apple ID to request a new one. Nothing was installed.")
    case .teamMismatch(let teams):
        return signCopy("无法签名安装 \(id)：主程序与扩展的描述文件来自不同团队（\(list(teams))）。请只保留同一团队的证书与描述文件。未安装任何应用。",
                        "Cannot sign \(id): the app and extension profiles come from different teams (\(list(teams))). Keep only one team's certificate and profiles. Nothing was installed.")
    }
}

/// Stage tokens from the worker and install pipeline are
/// log tokens, never user copy; map each to a sentence so
/// an install in progress always says what it is doing.
func signingStageDescription(_ token: String) -> String {
    switch token {
    case "Apple ID":
        return signCopy("正在用 Apple ID 申请描述文件…", "Requesting profiles with your Apple ID…")
    case "Apple Developer":
        return signCopy("正在向 Apple 开发者服务申请描述文件…", "Requesting profiles from the Apple Developer service…")
    case "ZSign":
        return signCopy("正在签名…", "Signing…")
    case "LocalDevVPN":
        return signCopy("正在连接本机安装通道（回环）…", "Connecting the local install channel (loopback)…")
    case "validate":
        return signCopy("正在检查安装包…", "Inspecting the package…")
    case "lookupBefore":
        return signCopy("正在确认设备上的现有版本…", "Checking the version already on this device…")
    case "upload":
        return signCopy("正在把签名后的应用传到安装通道…", "Uploading the signed app to the install channel…")
    case "installOrUpgrade":
        return signCopy("正在安装…", "Installing…")
    case "lookupAfter":
        return signCopy("正在回读确认安装结果…", "Verifying the installed result…")
    case "cleanup":
        return signCopy("正在清理临时文件…", "Cleaning up temporary files…")
    default:
        return signCopy("正在处理…", "Working…")
    }
}

func signingInstallStageName(_ stage: DVTInstallStage) -> String {
    switch stage {
    case .validate: return signCopy("检查安装包", "validate")
    case .lookupBefore: return signCopy("确认现有版本", "lookupBefore")
    case .upload: return signCopy("上传到安装通道", "upload")
    case .installOrUpgrade: return signCopy("系统安装", "installOrUpgrade")
    case .lookupAfter: return signCopy("回读确认", "lookupAfter")
    case .cleanup: return signCopy("清理临时文件", "cleanup")
    }
}

/// DVT failures must name their stage and, for unmapped FFI
/// errors, the raw code/sub-code/message. Rendering only the
/// localised "unknown error" string (57000011 device report)
/// made pairing, tunnel, upload and system-install failures
/// indistinguishable.
func signingDVTDescription(_ issue: DVTError, stage: DVTInstallStage?) -> String {
    let stageText = stage.map { signingInstallStageName($0) }
    if case .underlying(let code, let subCode, let message) = issue {
        let category: String
        switch code {
        case 104: category = "XPC"
        case 106: category = "AFC"
        case 107: category = "InstallationProxy"
        case 203: category = "ApplicationVerificationFailed"
        case 16, 36: category = "InternalError"
        default: category = "FFI"
        }
        let detail = category + " · " + String(message.prefix(240))
        if let stage, let stageText {
            return signCopy("安装在\(stageText)阶段被系统拒绝（错误码 \(code)/\(subCode)：\(detail)）。未确认安装成功；请确认配对、回环连接与开发者模式后重试，反复出现请导出诊断反馈。",
                            "Install was rejected at the \(stage.rawValue) stage (code \(code)/\(subCode): \(detail)). Installation is not confirmed; check pairing, the loopback and Developer Mode, then retry or export diagnostics.")
        }
        return signCopy("本机通道出错（错误码 \(code)/\(subCode)：\(detail)）。请确认配对与回环连接后重试。",
                        "The local channel failed (code \(code)/\(subCode): \(detail)). Check pairing and the loopback, then retry.")
    }
    if let stage, let stageText {
        return signCopy("安装在\(stageText)阶段失败：", "Install failed at the \(stage.rawValue) stage: ")
            + L(issue.messageKey)
    }
    return L(issue.messageKey)
}

func signingDescription(_ error: Error) -> String {
    switch error {
    case let failure as URLError:
        if failure.code == .cancelled {
            return signCopy("操作已取消。", "Canceled.")
        }
        return signCopy("网络请求未完成，请检查连接。", "The network request did not complete. Check your connection.")
    case let issue as SigningProfileError: return signingProfileDiagnosisDescription(issue)
    case let issue as SigningRenameError:
        return String(format: hubText(
            "无法改包名安装：以下扩展改名后没有绑定新包名且包含证书的未过期描述文件：%@。每个扩展都要有自己的描述文件（或通配描述文件）；未安装任何应用，也没有删除任何扩展。",
            "Cannot install with a renamed bundle ID: no unexpired profile containing the certificate is bound to the renamed extension identifier(s): %@. Each extension needs its own profile (or a wildcard profile). Nothing was installed and no extension was removed."),
            issue.missingComponents
                .map { "\($0.originalID) → \($0.renamedID)" }
                .joined(separator: "、"))
    case let issue as SigningFailure:
        switch issue {
        case .invalidIdentity: return signCopy("证书文件无法解析，或密码与证书不匹配。请重新选择 .p12 并核对密码。", "The certificate file could not be read, or the password does not match. Re-select the .p12 and check the password.")
        case .untrustedProfile: return signCopy("描述文件未通过签名或设备授权检查。", "Profile signature or device authorization check failed.")
        case .profileMismatch: return signCopy("描述文件与证书不匹配：证书不在描述文件内，或团队/标识符不同。通配描述文件可直接导入。", "A profile does not match the certificate, or has expired. Check the certificate, team and each app and extension identifier.")
        case .missingCapability: return signCopy("描述文件缺少当前安装包需要的权限（Full 需要应用组与 packet-tunnel 网络扩展；Free 不需要网络扩展）。可在证书能力检测页查看实际授予情况。", "A profile lacks a capability this package needs (Full needs the App Group and packet-tunnel; Free needs no network extension). See the capability check for actual grants.")
        case .expired: return signCopy("证书或描述文件已过期，请换未过期的证书或描述文件。", "The certificate or a profile has expired. Use unexpired material.")
        case .noExtension: return signCopy("新证书和描述文件未延长有效期。", "The new identity and profiles do not extend validity.")
        case .invalidPackage: return signCopy("安装包结构不完整或无法检查。", "The package is incomplete or could not be inspected.")
        case .duplicateBundle: return signCopy("安装包里有重复的应用标识符。", "The package contains duplicate bundle identifiers.")
        case .signingFailed: return signCopy("签名执行失败，请核对证书与描述文件后重试。", "Signing failed. Check the certificate and profiles, then retry.")
        case .readbackFailed: return signCopy("签名后回读校验未通过，未提交安装。", "Post-signing verification failed; nothing was installed.")
        }
    case let issue as SigningLocalError:
        switch issue {
        case .notificationPermission: return signCopy("请在系统设置中允许紫序发送通知。", "Allow LilaShift notifications in Settings.")
        case .importLimit: return signCopy("文件为空或超出导入限制。", "File is empty or exceeds the import limit.")
        case .useRenewal: return signCopy("请使用上方的续签功能更新紫序。", "Use renewal to update LilaShift.")
        case .invalidArchive: return signCopy("无法检查安装包，或包含受保护的可执行文件。", "Invalid package or protected executable.")
        case .missingAccountOrProfiles: return signCopy("需要有效期更长的当前安装包组件描述文件（Free 为主程序与分享扩展，Full 再加隧道扩展），或登录 Apple ID / 配置开发者团队。", "Provide newer profiles for this package's components (Free: app and share extension; Full: plus the tunnel), or sign in with an Apple ID / configure a developer team.")
        case .installUnverified: return signCopy("未确认实际安装结果。", "Installation could not be verified.")
        case .renewalPending: return signCopy("上次续签仍在等待验证。", "The last renewal still needs verification.")
        case .reminderMissing: return signCopy("未能确认到期提醒。", "Could not confirm the scheduled reminder.")
        case .wrongTeam: return signCopy("应用标识或开发团队与当前安装不符。", "The app or team differs from this installation.")
        case .storage: return signCopy("无法保存签名资料。", "Could not save the signing material.")
        case .readback: return signCopy("签名资料保存后读回校验未通过，未确认保存成功，请重试。",
                                        "Saved signing material failed readback verification; the save is not confirmed. Retry.")
        case .profileTeamMismatch: return signCopy("所选描述文件不属于同一个开发团队，未保存。请只选择同一团队的描述文件。",
                                                   "The selected profiles belong to different teams; nothing was saved. Choose profiles from one team.")
        case .profileDeviceMismatch: return signCopy("描述文件未包含本机 UDID（也不是全设备描述文件），未保存。请换包含本机的描述文件。",
                                                     "A profile does not include this device's UDID and is not an all-device profile; nothing was saved.")
        case .profileDeviceUnknown: return signCopy("尚未识别本机 UDID，无法校验描述文件是否包含本机，未保存。请先完成配对识别或填写 UDID 后重试。",
                                                    "This device's UDID is not known yet, so profiles cannot be checked against it; nothing was saved. Pair or enter the UDID first.")
        case .staleTask: return signCopy("列表已更新，刚才选择的应用与当前记录不一致，未执行。请刷新后重新选择。",
                                         "The list changed and the selected app no longer matches the current record; nothing ran. Refresh and select again.")
        case .renewalSuspended(let reason):
            return signingSuspensionDescription(reason)
        case .keychain(let status):
            return signCopy("本机钥匙串读写失败（错误码 \(status)），请解锁设备后重试。",
                            "Keychain access failed (code \(status)). Unlock the device and retry.")
        }
    case let issue as AppleIDError:
        switch issue {
        case .localValidation(let field):
            switch field {
            case "username":
                return signCopy("本地校验失败：Apple ID 邮箱为空，请填写后重试。未向苹果发送任何请求。",
                                "Local check failed: the Apple ID email is empty. Nothing was sent to Apple.")
            case "password":
                return signCopy("本地校验失败：密码为空，请填写主密码（不要用 App 专用密码）。未向苹果发送任何请求。",
                                "Local check failed: the password is empty. Use the main password, not an app-specific password. Nothing was sent to Apple.")
            case "udid":
                return signCopy("本地校验失败：本机 UDID 格式不正确，请重新配对识别后再登录。未向苹果发送任何请求。",
                                "Local check failed: the device UDID format is invalid. Re-pair to identify it, then sign in. Nothing was sent to Apple.")
            default:
                return signCopy("本地校验失败：应用标识不正确。未向苹果发送任何请求。",
                                "Local check failed: invalid app identifier. Nothing was sent to Apple.")
            }
        case .invalidCredentials(let code) where code == -22406:
            // -22406 is Apple's "enter the correct password" at the
            // SRP proof step, not a lockout or anisette failure.
            return signCopy("Apple ID 密码不正确（代码 -22406，登录阶段）。请核对主密码，不要用 App 专用密码；连续输错会锁定账号，不要反复重试。若确认密码无误仍出现，先在苹果官网登录确认账号状态。",
                            "The Apple ID password is incorrect (code -22406, sign-in stage). Check the main password, not an app-specific password; repeated failures can lock the account. If the password is certainly right, check the account on Apple's site first.")
        case .invalidCredentials(let code):
            return signCopy("Apple 未识别这个账号或密码（代码 \(code)，登录阶段）。请核对 Apple ID 邮箱与主密码，不要用 App 专用密码；连续失败会锁定账号，不要反复重试。",
                            "Apple did not recognise this account or password (code \(code), sign-in stage). Check the Apple ID email and main password, not an app-specific password; repeated failures can lock the account.")
        case .anisetteIdentity(let code) where code == -23782:
            return signCopy("苹果拒绝了 anisette 服务器的老 Mac 身份（代码 -23782，anisette 阶段），已自动换新身份重试仍未通过，与账号密码无关。换一个 anisette 服务器再试，不要反复重试登录。",
                            "Apple rejected the anisette server's old Mac identity (code -23782, anisette stage), and the automatic newer-identity retry did not pass either. This is not a password problem. Try another anisette server; do not keep retrying sign-in.")
        case .anisetteIdentity(let code):
            return signCopy("苹果拒绝了 anisette 机器身份（代码 \(code)，anisette 阶段），与账号密码无关。换一个 anisette 服务器或换网络再试，不要反复重试登录。",
                            "Apple rejected the anisette machine identity (code \(code), anisette stage); this is not a password problem. Try another anisette server or network; do not keep retrying sign-in.")
        case .twoFactorRejected:
            return signCopy("双重验证未通过。重新登录并输入最新验证码。",
                            "Two-factor verification failed. Sign in again with a fresh code.")
        case .invalidServer:
            return signCopy("anisette 服务器地址无效，需要 https 地址。",
                            "Invalid anisette server address; an https URL is required.")
        case .anisette(let detail):
            if detail.contains("-45061") {
                return signCopy("anisette 服务器身份被苹果拒绝（代码 -45061，anisette 阶段），与账号密码无关。换一个 anisette 服务器再试，不要反复重试登录。",
                                "The anisette server identity was rejected by Apple (code -45061, anisette stage); this is not a password problem. Try another anisette server.")
            }
            return signCopy("anisette 服务器出错（anisette 阶段），与账号密码无关。可换一个服务器或换网络重试。",
                            "Anisette server error (anisette stage); this is not a password problem. Try another server or network.")
        case .grandSlam(let code, _):
            return signCopy("苹果登录服务返回错误（代码 \(code)，登录阶段），稍后重试；反复出现时先在苹果官网确认账号状态，不要连续重试。",
                            "Apple sign-in returned error \(code) (sign-in stage). Retry later, or check the account on Apple's site.")
        case .developer(let code, _):
            return signCopy("登录已通过，但苹果开发者服务返回错误（代码 \(code)，申请证书阶段），稍后重试。",
                            "Sign-in passed, but the Apple Developer service returned error \(code) (certificate stage). Retry later.")
        case .http(let status):
            return signCopy("苹果服务器返回 HTTP ", "Apple returned HTTP ") + String(status)
                + signCopy("（网络阶段），稍后重试或换网络。", " (network stage). Retry later or on another network.")
        case .noPersonalTeam:
            return signCopy("这个 Apple ID 没有可用的个人团队。", "No personal team on this Apple ID.")
        case .certificateLimit:
            return signCopy("免费团队已有一张开发证书，苹果不允许再申请。不会替你吊销它（吊销会让用它签的应用失效）；请用原证书导入，或在苹果开发者网站吊销后重试。",
                            "The free team already has a development certificate. It will not be revoked for you; import it, or revoke it on Apple's developer site and retry.")
        case .appIDLimit:
            return signCopy("免费账号的 App ID 数量已达上限（7 天内最多 10 个），等旧的过期后再试。",
                            "Free-account App ID limit reached (10 per 7 days). Wait for old ones to expire.")
        case .invalidResponse:
            return signCopy("苹果返回了无法识别的响应，稍后重试。", "Unrecognised response from Apple. Retry later.")
        case .teamChoiceRequired:
            return signCopy("这个 Apple ID 有多个团队且未选择，已取消登录。重新登录并选择要使用的团队（续签应选当前安装的团队）。", "This Apple ID has several teams and none was chosen, so sign-in was cancelled. Sign in again and pick a team (for renewal, the installed copy's team).")
        }
    case let issue as ProvisioningError:
        switch issue {
        case .configuration:
            return signCopy("团队资料填写有误，请逐项核对 Issuer ID、Key ID、本机 UDID 和 .p8 密钥。",
                            "Team details are invalid. Check the Issuer ID, Key ID, device UDID and .p8 key.")
        case .device:
            return signCopy("苹果开发者账号里没有这台已注册且启用的设备，请核对 UDID。",
                            "This device is not registered and enabled on the developer account. Check the UDID.")
        case .certificate:
            return signCopy("苹果开发者账号里找不到与本机证书对应的证书。",
                            "No matching certificate was found on the developer account.")
        case .bundle:
            return signCopy("苹果开发者账号里缺少紫序或其扩展的 App ID。",
                            "An App ID for LilaShift or an extension is missing on the developer account.")
        case .invalidResponse:
            return signCopy("苹果开发者服务返回了无法识别的响应，稍后重试。",
                            "Unrecognised response from the developer service. Retry later.")
        case .apple(let status, _) where status == 401 || status == 403:
            return signCopy("开发者服务未授权此操作，请核对团队和权限。", "The developer service did not authorize this action. Check your team and permissions.")
        case .apple(let status, _):
            return signCopy("苹果开发者服务返回 HTTP \(status)，稍后重试或换网络。",
                            "The developer service returned HTTP \(status). Retry later or on another network.")
        }
    case let issue as DVTError: return signingDVTDescription(issue, stage: nil)
    case let issue as DVTInstallError:
        switch issue {
        case .transport(let stage, let underlying):
            return signingDVTDescription(underlying, stage: stage)
        case .invalidPackage(let detail):
            return signCopy("安装包检查未通过（检查阶段：\(detail)），未提交安装。",
                            "Package inspection failed (validate stage: \(detail)); nothing was installed.")
        case .fairPlayEncrypted:
            return signCopy("该应用带有 FairPlay 加密，无法签名安装。", "This app is FairPlay-encrypted and cannot be signed.")
        case .alreadyInProgress:
            return signCopy("已有签名或安装任务正在进行，请等它结束。", "Another signing or install task is already running.")
        case .cancelled:
            return signCopy("操作已取消。", "The operation was cancelled.")
        case .lookupMismatch(let detail):
            return signCopy("安装后回读确认失败（回读阶段：\(detail)），请打开应用核对是否已安装。",
                            "Post-install verification failed (lookupAfter stage: \(detail)). Open the app to check whether it installed.")
        case .notInstalled:
            return signCopy("该应用已不在设备上，续签已暂停，不会重新安装它。", "This app is no longer installed; renewal is paused and will not reinstall it.")
        case .installedMismatch:
            return signCopy("设备上已是其他版本，续签已暂停，不会用旧缓存覆盖。", "A different version is installed; renewal is paused and will not overwrite it with the old cache.")
        case .generic(let stage, let message):
            return signCopy("本机安装通道在\(signingInstallStageName(stage))阶段出错（\(message)），请确认配对与回环连接后重试。",
                            "The local install channel failed at the \(stage.rawValue) stage (\(message)). Check pairing and the loopback, then retry.")
        }
    default:
        let ns = error as NSError
        return signCopy("操作失败（错误码 \(ns.code)），请重试；若反复出现，请导出诊断后反馈。",
                        "The operation failed (code \(ns.code)). Retry, or export diagnostics if it keeps happening.")
    }
}

/// Decides the message after a save: success is claimed only
/// when the post-save overview readback also succeeded. An
/// overview error is never overwritten by a "saved" message.
func signingSaveOutcome(success: String, overviewError: String?) -> (message: String, ok: Bool) {
    if let overviewError { return (overviewError, false) }
    return (success, true)
}

/// User-facing reason a recorded app's renewal is paused,
/// with the way out. Shown in the list and in results.
func signingSuspensionDescription(_ reason: SignedAppSuspension) -> String {
    switch reason {
    case .notInstalled:
        return signCopy("续签已暂停：该应用已不在设备上，不会自动重新安装。重新安装后可恢复续签，或移除这条记录。",
                        "Renewal paused: this app is no longer installed and will not be reinstalled automatically. Reinstall it to resume, or remove the record.")
    case .installedVersionMismatch:
        return signCopy("续签已暂停：设备上已是其他版本，不会用旧缓存覆盖。手动导入当前版本安装后将更新记录，或移除这条记录。",
                        "Renewal paused: a different version is installed and will not be overwritten by the old cache. Import and install the current version to update the record, or remove it.")
    case .installedUnverifiable:
        return signCopy("续签已暂停：无法确认设备上安装的版本，未冒险覆盖。确认安装通道正常后恢复续签重试。",
                        "Renewal paused: the installed version could not be confirmed, so nothing was overwritten. Resume to retry once the install channel works.")
    case .cacheMissing:
        return signCopy("续签已暂停：本机续签缓存已不存在。重新导入该应用安装后将重建缓存，或移除这条记录。",
                        "Renewal paused: the renewal cache is gone. Import and install the app again to rebuild it, or remove the record.")
    case .cacheMismatch:
        return signCopy("续签已暂停：续签缓存与记录的标识或版本不一致，未使用它安装。清理缓存后重新导入，或移除这条记录。",
                        "Renewal paused: the cache does not match the recorded identifier or version and was not used. Clear the cache and re-import, or remove the record.")
    case .cacheSaveFailed:
        return signCopy("续签已暂停：上次安装已确认，但续签缓存保存失败，记录可能与设备不一致。重新导入当前版本安装可修复，或移除这条记录。",
                        "Renewal paused: the last install was verified but saving the renewal cache failed, so the record may not match the device. Re-import the current version to repair, or remove the record.")
    }
}

/// Partial-success suffix when the install verified but
/// saving the renewal cache and/or record did not. Empty
/// on a clean commit; never turns a verified install into
/// a reported failure.
func signingCacheOutcomeSuffix(_ commit: SigningCacheCommit) -> String {
    guard let error = commit.error, !commit.cacheSaved else { return "" }
    let reason: String
    switch error {
    case .outOfSpace:
        reason = signCopy("磁盘空间不足", "not enough disk space")
    case .copyFailed:
        reason = signCopy("缓存复制失败", "the cache copy failed")
    case .verificationFailed:
        reason = signCopy("缓存校验未通过", "cache verification failed")
    case .registryFailed:
        reason = signCopy("续签记录保存失败", "saving the renewal record failed")
    case .storageUnavailable:
        reason = signCopy("本机存储目录不可用", "the local storage directory is unavailable")
    }
    if commit.registrySaved {
        return signCopy("。但续签缓存保存失败（\(reason)）；记录已更新且旧缓存仍为同一版本，下次续签前请确认缓存可用，必要时重新导入。",
                        ". But saving the renewal cache failed (\(reason)); the record was updated and the old cache is the same version. Check the cache before the next renewal, or re-import.")
    }
    return signCopy("。但续签缓存与记录保存失败（\(reason)），自动续签未建立或已暂停；请重新导入当前版本安装以修复。",
                    ". But saving the renewal cache and record failed (\(reason)); auto-renewal was not established or is paused. Re-import the current version to repair.")
}

private final class SigningNotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    static let shared = SigningNotificationDelegate()
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler handler: @escaping (UNNotificationPresentationOptions) -> Void) {
        if notification.request.identifier.hasPrefix("aurora.signing.") || notification.request.identifier.hasPrefix("aurora.sideload.") || notification.request.identifier == "aurora.audio.check" { handler([.banner, .list, .sound]) }
        else { handler([]) }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        defer { completionHandler() }
        let request = response.notification.request
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier else { return }
        if request.identifier.hasPrefix("aurora.sideload."),
           let id = request.content.userInfo["trackedID"] as? String,
           let version = request.content.userInfo["version"] as? String {
            Task { @MainActor in await SideloadCenter.shared.follow(id: id, version: version) }
        } else if request.identifier.hasPrefix("aurora.signing.") {
            Task { @MainActor in SideloadCenter.shared.showSigning = true }
        }
    }
}

@MainActor
final class SigningCenter: ObservableObject {
    static let shared = SigningCenter()
    static let taskID = "com.fafa.lilashift.aurora.signing.refresh"
    private static let reminderPrefix = "aurora.signing.expiry."
    private static let remindedPrefix = "aurora.signing.reminded."
    private static let failureNotifiedPrefix = "aurora.signing.failureNotified."
    private static let autoKey = "aurora.signing.auto"
    private static let alertKey = "aurora.signing.notifications"
    private static let leadKey = "aurora.signing.reminderLeadDays"
    private static let retryKey = "aurora.signing.retry"
    private static let lastKey = "aurora.signing.lastResult"
    private static let backgroundAtKey = "aurora.signing.backgroundAt"
    private static let backgroundOKKey = "aurora.signing.backgroundOK"
    private static let backgroundErrorKey = "aurora.signing.backgroundError"
    private let worker = SigningWorker()
    private var checking = false
    private let defaults = UserDefaults.standard
    private let notifications = UNUserNotificationCenter.current()

    @Published private(set) var overview = SigningOverview()
    @Published private(set) var busy = false
    @Published private(set) var message = UserDefaults.standard.string(forKey: SigningCenter.lastKey) ?? ""
    /// Whether `message` reports a failure, so the status
    /// line beside the install button can colour it. Stage
    /// updates and successes clear it.
    @Published private(set) var messageFailed = false
    @Published private(set) var automatic = UserDefaults.standard.bool(forKey: autoKey)
    @Published private(set) var alerts = UserDefaults.standard.bool(forKey: alertKey)
    /// First-reminder lead; the 2-day attempt and 1-day
    /// urgent stages are fixed policy and cannot move later.
    @Published private(set) var reminderLeadDays: Int = {
        let saved = UserDefaults.standard.integer(forKey: SigningCenter.leadKey)
        return (3...6).contains(saved) ? saved : 3
    }()
    @Published private(set) var deliveryWarning = ""
    /// Last background check outcome, kept separate from
    /// `automatic`: being allowed to schedule is not the
    /// same as a background renewal having succeeded.
    @Published private(set) var lastBackgroundAt: Date? =
        UserDefaults.standard.object(forKey: SigningCenter.backgroundAtKey) as? Date
    @Published private(set) var lastBackgroundSucceeded: Bool? =
        UserDefaults.standard.object(forKey: SigningCenter.backgroundOKKey) as? Bool
    @Published private(set) var lastBackgroundError: String =
        UserDefaults.standard.string(forKey: SigningCenter.backgroundErrorKey) ?? ""
    @Published private(set) var twoFactorPrompt: String?
    private var twoFactorContinuation: CheckedContinuation<String, Error>?
    @Published private(set) var teamChoices: [AppleTeam]?
    private var teamContinuation: CheckedContinuation<String, Error>?

    static func register() {
        let center = UNUserNotificationCenter.current()
        if center.delegate == nil { center.delegate = SigningNotificationDelegate.shared }
        BGTaskScheduler.shared.register(forTaskWithIdentifier: taskID, using: nil) { task in
            let work = Task { @MainActor in await shared.checkDue(background: true) }
            task.expirationHandler = { work.cancel() }
            Task {
                let ok = await work.value
                task.setTaskCompleted(success: ok && !work.isCancelled)
            }
        }
    }

    /// Returns the error description when the overview could
    /// not be read, so save flows can refuse to claim success
    /// on top of it. The message is still set for plain
    /// refresh callers that ignore the result.
    @discardableResult
    func readOverview() async -> String? {
        do { overview = try await worker.overview(); return nil }
        catch {
            let description = signingDescription(error)
            message = description
            messageFailed = true
            return description
        }
    }

    private func record(_ value: String, failed: Bool = false) {
        message = value
        messageFailed = failed
        defaults.set(value, forKey: Self.lastKey)
    }

    private func permission(prompt: Bool) async throws {
        let settings = await notifications.notificationSettings()
        if settings.authorizationStatus == .notDetermined && prompt {
            if try await notifications.requestAuthorization(options: [.alert, .sound]) { return }
        }
        guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else {
            throw SigningLocalError.notificationPermission
        }
    }

    private func enqueue(_ text: String, id: String, date: Date? = nil) async throws {
        try await permission(prompt: false)
        let content = UNMutableNotificationContent()
        content.title = GestaltBrand.productTitle
        content.body = text
        content.sound = NotificationAudio.current
        let trigger = date.map { UNTimeIntervalNotificationTrigger(timeInterval: max(1, $0.timeIntervalSinceNow), repeats: false) }
        try await notifications.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
    }

    /// Every expiry that can need reminders or renewal:
    /// LilaShift itself plus each recorded app. Suspended
    /// records are excluded until resumed; an expired
    /// record never blocks the others.
    private var reminderCandidates: [SigningPolicy.ReminderCandidate] {
        var candidates: [SigningPolicy.ReminderCandidate] = []
        if let installed = overview.installed {
            candidates.append(SigningPolicy.ReminderCandidate(
                id: SigningPolicy.aurora, label: GestaltBrand.productTitle,
                expiry: installed.expiry, suspended: false))
        }
        for app in overview.signedApps {
            candidates.append(SigningPolicy.ReminderCandidate(
                id: app.bundleID, label: app.bundleID,
                expiry: app.expiry, suspended: app.suspension != nil))
        }
        return candidates
    }

    private var reminderPlan: SigningPolicy.ReminderPlan {
        SigningPolicy.reminderPlan(candidates: reminderCandidates, now: Date(),
                                   firstLeadDays: reminderLeadDays)
    }

    private func clearReminderMarkers() {
        for key in defaults.dictionaryRepresentation().keys
        where key.hasPrefix(Self.remindedPrefix) {
            defaults.removeObject(forKey: key)
        }
    }

    private func removeAllReminders() async {
        let pending = await notifications.pendingNotificationRequests()
        notifications.removePendingNotificationRequests(withIdentifiers:
            pending.map(\.identifier).filter { $0.hasPrefix(Self.reminderPrefix) })
        clearReminderMarkers()
    }

    /// Synchronises per-app staged reminders with the
    /// current records. Future expiries get first/attempt/
    /// urgent reminders per app; already-expired entries
    /// get one expired notice per expiry; having nothing
    /// to remind about is success, not an error. Immediate
    /// stages fire once per expiry (marker), never on
    /// every refresh, and stale reminders from removed or
    /// renewed records are withdrawn.
    private func syncReminder() async throws {
        let plan = reminderPlan
        var desired: Set<String> = []
        var jobs: [(id: String, text: String, date: Date?, expiry: Date, marker: String)] = []
        for item in plan.scheduled {
            let id = Self.reminderPrefix + item.candidateID + "." + item.kind.rawValue
            desired.insert(id)
            let text: String
            switch item.kind {
            case .first:
                text = signCopy("\(item.label) 的签名将在 \(item.leadDays) 天内到期，请检查续签。到期时间 ",
                                "\(item.label) signing expires within \(item.leadDays) days. Check renewal. Expires ")
                    + item.expiry.formatted()
            case .attempt:
                text = signCopy("\(item.label) 的签名还有 2 天到期，自动续签将尝试运行；也可打开紫序立即续签。到期时间 ",
                                "\(item.label) signing expires in 2 days. Auto-renewal will try; or open LilaShift to renew now. Expires ")
                    + item.expiry.formatted()
            case .urgent:
                text = signCopy("重要：\(item.label) 的签名将在 1 天内到期，请立即打开紫序续签。到期时间 ",
                                "Important: \(item.label) signing expires within 1 day. Open LilaShift and renew now. Expires ")
                    + item.expiry.formatted()
            }
            jobs.append((id, text, item.date, item.expiry,
                         Self.remindedPrefix + item.candidateID + "." + item.kind.rawValue))
        }
        for item in plan.expired {
            let id = Self.reminderPrefix + item.candidateID + ".expired"
            desired.insert(id)
            let text = signCopy("\(item.label) 的签名已过期（到期时间 ",
                                "\(item.label) signing has expired (expired ")
                + item.expiry.formatted()
                + signCopy("）。打开紫序续签或重新安装；其他应用的提醒不受影响。",
                           "). Open LilaShift to renew or reinstall; other apps' reminders are unaffected.")
            jobs.append((id, text, nil, item.expiry,
                         Self.remindedPrefix + item.candidateID + ".expired"))
        }
        let pending = await notifications.pendingNotificationRequests()
        notifications.removePendingNotificationRequests(withIdentifiers:
            pending.map(\.identifier).filter {
                $0.hasPrefix(Self.reminderPrefix) && !desired.contains($0)
            })
        for job in jobs {
            let alreadyPending = pending.contains {
                $0.identifier == job.id && $0.content.body == job.text
            }
            if alreadyPending { continue }
            let immediate = job.date.map { $0.timeIntervalSinceNow <= 2 } ?? true
            if immediate, defaults.object(forKey: job.marker) as? Date == job.expiry {
                continue
            }
            try await enqueue(job.text, id: job.id, date: job.date)
            if let date = job.date, date.timeIntervalSinceNow > 5 {
                guard await notifications.pendingNotificationRequests()
                    .contains(where: { $0.identifier == job.id }) else {
                    throw SigningLocalError.reminderMissing
                }
            }
            defaults.set(job.expiry, forKey: job.marker)
        }
    }

    private func notifyResult(_ text: String, failed: Bool = false) async {
        record(text, failed: failed)
        do {
            try await enqueue(text, id: "aurora.signing." + UUID().uuidString)
            deliveryWarning = ""
        } catch { deliveryWarning = signingDescription(error) }
    }

    /// Recomputes reminders and the background wake-up from
    /// the current records after any change (install,
    /// renewal, removal, suspension, material save).
    private func syncScheduling() async {
        if alerts {
            do { try await syncReminder(); deliveryWarning = "" }
            catch { deliveryWarning = signingDescription(error) }
        }
        if automatic {
            do { try schedule() } catch {
                deliveryWarning = signingDescription(error)
            }
        }
    }

    /// Changing the lead time reschedules pending reminders;
    /// already-reminded markers are cleared so an earlier
    /// lead can still fire for the same expiry.
    func setReminderLeadDays(_ days: Int) async {
        let clamped = min(6, max(3, days))
        guard clamped != reminderLeadDays else { return }
        reminderLeadDays = clamped
        defaults.set(clamped, forKey: Self.leadKey)
        guard alerts else { return }
        await removeAllReminders()
        do { try await syncReminder(); deliveryWarning = "" }
        catch { deliveryWarning = signingDescription(error) }
    }

    func setAlerts(_ enabled: Bool) async {
        do {
            if enabled {
                try await permission(prompt: true)
                // Expired-only or empty record sets still
                // enable alerts: future records sync when
                // they appear.
                try await syncReminder()
            } else {
                disableAuto()
                await removeAllReminders()
            }
            alerts = enabled
            defaults.set(enabled, forKey: Self.alertKey)
            deliveryWarning = ""
        } catch { deliveryWarning = signingDescription(error) }
    }

    /// Submits the next background wake-up at the earliest
    /// attempt window (or soon when something is due or
    /// expired). With nothing to renew there is simply no
    /// wake-up; that is not an error and does not turn
    /// automatic renewal off.
    private func schedule() throws {
        guard let wake = reminderPlan.nextWake else {
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.taskID)
            return
        }
        let request = BGProcessingTaskRequest(identifier: Self.taskID)
        request.requiresExternalPower = false
        request.requiresNetworkConnectivity =
            overview.hasTeam || overview.appleIDUsername != nil
        let retry = defaults.object(forKey: Self.retryKey) as? Date ?? .distantPast
        request.earliestBeginDate = max(retry, wake, Date().addingTimeInterval(300))
        try BGTaskScheduler.shared.submit(request)
    }

    private func disableAuto() {
        automatic = false
        defaults.set(false, forKey: Self.autoKey)
        defaults.removeObject(forKey: Self.retryKey)
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.taskID)
    }

    func setAutomatic(_ enabled: Bool) async {
        guard enabled else { disableAuto(); return }
        await setAlerts(true)
        guard alerts else { return }
        guard overview.certificateExpiry != nil else {
            record(signingDescription(SigningFailure.invalidIdentity))
            return
        }
        // Allowed to schedule from here on. A scheduling
        // submission failure is reported as a warning and
        // retried on the next check; it does not silently
        // revoke the user's choice, and it is not confused
        // with a background renewal having succeeded.
        automatic = true
        defaults.set(true, forKey: Self.autoKey)
        do { try schedule(); deliveryWarning = "" }
        catch { deliveryWarning = signingDescription(error) }
        _ = await checkDue()
    }

    private func recordBackground(ok: Bool, error: String) {
        lastBackgroundAt = Date()
        lastBackgroundSucceeded = ok
        lastBackgroundError = ok ? "" : error
        defaults.set(lastBackgroundAt, forKey: Self.backgroundAtKey)
        defaults.set(ok, forKey: Self.backgroundOKKey)
        defaults.set(lastBackgroundError, forKey: Self.backgroundErrorKey)
    }

    @discardableResult
    func checkDue(background: Bool = false) async -> Bool {
        guard !busy, !checking else {
            if background {
                recordBackground(ok: false, error: signCopy(
                    "已有签名任务在进行，本次后台检查未运行。",
                    "Another signing task was running; this background check did not run."))
            }
            return false
        }
        checking = true
        defer { checking = false }
        let pending = await worker.pending()
        guard automatic || alerts || pending != nil else {
            if background { recordBackground(ok: true, error: "") }
            return true
        }
        await readOverview()
        var failure = ""
        if let pending {
            do {
                if try await worker.confirm(pending) {
                    await worker.recordRenewal(succeeded: true, expiry: pending.expected.expiry)
                    try await worker.clearPending()
                    defaults.removeObject(forKey: Self.retryKey)
                    await notifyResult(signCopy("紫序续签成功，有效期已更新至 ", "Renewal verified through ") + pending.expected.expiry.formatted())
                    await readOverview()
                } else if Date().timeIntervalSince(pending.requested) > 600 {
                    await worker.recordRenewal(succeeded: false, expiry: nil)
                    try await worker.clearPending()
                    failure = signCopy("续签失败，已安装的描述文件没有更新。", "Renewal failed. Installed profiles did not change.")
                    await notifyResult(failure)
                } else {
                    if automatic { try? schedule() }
                    if background {
                        recordBackground(ok: false, error: signCopy(
                            "上次续签仍在等待验证。", "The last renewal still needs verification."))
                    }
                    return false
                }
            } catch {
                failure = signingDescription(error)
                record(failure)
                if automatic { try? schedule() }
                if background { recordBackground(ok: false, error: failure) }
                return false
            }
        }
        await syncScheduling()
        guard automatic else {
            if background { recordBackground(ok: failure.isEmpty, error: failure) }
            return failure.isEmpty
        }
        // Other apps first: renewing LilaShift reinstalls this
        // process and may terminate it before they run.
        // Suspended and stopped records are skipped; expired
        // ones are due immediately.
        var appsOK = true
        for app in overview.signedApps where app.autoRenewActive && app.expiry.timeIntervalSinceNow <= 2 * 86400 {
            let key = "aurora.signing.appRetry." + app.bundleID
            let retry = defaults.object(forKey: key) as? Date ?? .distantPast
            guard retry <= Date() else { continue }
            defaults.set(Date().addingTimeInterval(4 * 3600), forKey: key)
            if await renewSignedApp(app, scheduled: true) {
                defaults.removeObject(forKey: key)
            } else {
                appsOK = false
                if failure.isEmpty { failure = message }
            }
            await readOverview()
        }
        var selfOK = true
        if let expiry = overview.installed?.expiry {
            let retry = defaults.object(forKey: Self.retryKey) as? Date ?? .distantPast
            if retry <= Date(), expiry.timeIntervalSinceNow <= 2 * 86400 {
                selfOK = await install(renewSelf: true, scheduled: true)
                if !selfOK, failure.isEmpty { failure = message }
            }
        }
        await readOverview()
        await syncScheduling()
        let ok = appsOK && selfOK && failure.isEmpty
        if background { recordBackground(ok: ok, error: failure) }
        return ok
    }

    func save(archive: Data, password: String, profiles: [Data], team: DeveloperTeam?,
              deviceUDID: String? = nil) async -> Bool {
        guard !busy else {
            record(signingDescription(DVTInstallError.alreadyInProgress), failed: true)
            return false
        }
        busy = true
        defer { busy = false }
        do {
            let before = overview.profileCount
            let count = try await worker.configure(archive: archive, password: password, profiles: profiles, team: team,
                                     deviceUDID: deviceUDID)
            let overviewError = await readOverview()
                ?? (overview.profileCount == count ? nil : signingDescription(SigningLocalError.readback))
            let outcome = signingSaveOutcome(
                success: signCopy("签名资料已加密保存在本机，描述文件 \(before) → \(overview.profileCount) 个（已校验与证书匹配及权限）。",
                                  "Signing material saved encrypted on this device; profiles \(before) → \(overview.profileCount), verified against the certificate and entitlements."),
                overviewError: overviewError)
            record(outcome.message)
            if outcome.ok {
                // Only a confirmed save turns automatic
                // renewal off and recomputes reminders; a
                // failed save keeps the previous setup.
                disableAuto()
                await syncScheduling()
            }
            return outcome.ok
        } catch { record(signingDescription(error)); return false }
    }

    /// Adds profiles to the saved certificate (no .p12 re-import).
    func saveProfiles(_ profiles: [Data], deviceUDID: String? = nil) async -> Bool {
        guard !busy else {
            record(signingDescription(DVTInstallError.alreadyInProgress), failed: true)
            return false
        }
        busy = true
        defer { busy = false }
        do {
            let before = overview.profileCount
            let count = try await worker.addProfiles(profiles, deviceUDID: deviceUDID)
            let overviewError = await readOverview()
                ?? (overview.profileCount == count ? nil : signingDescription(SigningLocalError.readback))
            let outcome = signingSaveOutcome(
                success: signCopy("描述文件已合并保存，描述文件 \(before) → \(overview.profileCount) 个（已校验与证书匹配及权限）。",
                                  "Profiles merged and saved; \(before) → \(overview.profileCount) profiles, verified against the certificate and entitlements."),
                overviewError: overviewError)
            record(outcome.message)
            if outcome.ok {
                // Only a confirmed save turns automatic
                // renewal off and recomputes reminders; a
                // failed save keeps the previous setup.
                disableAuto()
                await syncScheduling()
            }
            return outcome.ok
        } catch { record(signingDescription(error)); return false }
    }

    @discardableResult
    func importIPA(_ url: URL) async -> Bool {
        guard !busy else {
            record(signingDescription(DVTInstallError.alreadyInProgress), failed: true)
            return false
        }
        busy = true
        defer { busy = false }
        do {
            try await worker.importIPA(url)
            record(signCopy("请核对应用标识和版本后再安装。", "Check the identifier and version before installing."))
        } catch {
            record(signingDescription(error), failed: true)
            await readOverview()
            return false
        }
        await readOverview()
        return true
    }

    /// Renew one previously signed other app from its kept
    /// IPA. The record snapshot shown in the interface is
    /// the task identity; the pending manual import is a
    /// separate area and is never touched by renewal.
    @discardableResult
    func renewSignedApp(_ app: SignedAppRecord, scheduled: Bool = false) async -> Bool {
        await perform(task: .renewApp(app), scheduled: scheduled)
    }

    func setAutoRenew(_ app: SignedAppRecord, enabled: Bool) async {
        guard !busy else {
            record(signingDescription(DVTInstallError.alreadyInProgress), failed: true)
            return
        }
        do {
            try await worker.setAutoRenew(app.bundleID, enabled: enabled)
            record(enabled
                ? signCopy("\(app.bundleID) 已恢复自动续签。", "\(app.bundleID) auto-renewal resumed.")
                : signCopy("\(app.bundleID) 已停止自动续签，记录与缓存保留。", "\(app.bundleID) auto-renewal stopped; record and cache kept."))
        } catch { record(signingDescription(error)) }
        await readOverview()
        await syncScheduling()
    }

    func resumeSignedApp(_ app: SignedAppRecord) async {
        guard !busy else {
            record(signingDescription(DVTInstallError.alreadyInProgress), failed: true)
            return
        }
        do {
            try await worker.resumeSignedApp(app.bundleID)
            record(signCopy("\(app.bundleID) 已恢复续签，下次检查会重新核对设备上的实际安装状态。",
                            "\(app.bundleID) renewal resumed; the next check re-verifies what is actually installed."))
        } catch { record(signingDescription(error)) }
        await readOverview()
        await syncScheduling()
    }

    func removeSignedApp(_ app: SignedAppRecord, clearCache: Bool) async {
        guard !busy else {
            record(signingDescription(DVTInstallError.alreadyInProgress), failed: true)
            return
        }
        do {
            try await worker.removeSignedApp(app.bundleID, clearCache: clearCache)
            record(signCopy("已移除 \(app.bundleID) 的续签记录\(clearCache ? "与缓存" : "")，设备上的应用未受影响。",
                            "Removed the renewal record\(clearCache ? " and cache" : "") for \(app.bundleID); the installed app is untouched."))
        } catch { record(signingDescription(error)) }
        await readOverview()
        await syncScheduling()
    }

    func clearSignedAppCache(_ app: SignedAppRecord) async {
        guard !busy else {
            record(signingDescription(DVTInstallError.alreadyInProgress), failed: true)
            return
        }
        do {
            try await worker.clearSignedAppCache(app.bundleID)
            record(signCopy("已清理 \(app.bundleID) 的续签缓存，续签已暂停；重新导入安装可重建。",
                            "Cleared the renewal cache for \(app.bundleID); renewal is paused until it is imported and installed again."))
        } catch { record(signingDescription(error)) }
        await readOverview()
        await syncScheduling()
    }

    /// Install the pending manual import the user confirmed.
    /// The confirmed identity must still be the pending one.
    /// `renameTarget` is the bound identifier the user
    /// confirmed renaming to, when the saved certificate
    /// cannot sign the package under its own identifier.
    @discardableResult
    func installPending(_ pending: PendingImport,
                        renameTarget: String? = nil) async -> Bool {
        await perform(task: .manual(pending), scheduled: false,
                      renameTarget: renameTarget)
    }

    @discardableResult
    func install(renewSelf: Bool, scheduled: Bool = false) async -> Bool {
        guard renewSelf else {
            // Manual installs go through installPending so
            // the confirmed identity is bound to the task.
            guard let pending = overview.pendingImport else {
                record(signingDescription(SigningLocalError.staleTask), failed: true)
                await readOverview()
                return false
            }
            return await installPending(pending)
        }
        return await perform(task: .renewSelf, scheduled: scheduled)
    }

    /// Scheduled-renewal failure notifications fire at most
    /// once per expiry per day; manual attempts always
    /// report. The message itself is still recorded.
    private func shouldNotifyFailure(id: String, expiry: Date?) -> Bool {
        let key = Self.failureNotifiedPrefix + id
        let stamp = expiry.map { String($0.timeIntervalSince1970) } ?? "none"
        if let saved = defaults.string(forKey: key) {
            let parts = saved.split(separator: "|")
            if parts.count == 2, String(parts[0]) == stamp,
               let at = TimeInterval(parts[1]),
               Date().timeIntervalSince1970 - at < 86400 {
                return false
            }
        }
        defaults.set(stamp + "|" + String(Date().timeIntervalSince1970), forKey: key)
        return true
    }

    @discardableResult
    private func perform(task: SigningInstallTask, scheduled: Bool,
                         renameTarget: String? = nil) async -> Bool {
        guard !busy else {
            record(signingDescription(DVTInstallError.alreadyInProgress), failed: true)
            return false
        }
        busy = true
        defer { busy = false }
        let renewSelf = task.isSelfRenewal
        let appID: String? = renewSelf ? nil : task.bundleID
        let isRenewal: Bool = {
            if case .renewApp = task { return true }
            return false
        }()
        if renewSelf && !scheduled { await setAlerts(true) }
        message = signCopy("正在检查签名资料…", "Checking identity…")
        messageFailed = false
        if renewSelf { defaults.set(Date().addingTimeInterval(4 * 3600), forKey: Self.retryKey) }
        do {
            let outcome = try await worker.signAndInstall(
                task: task, renameTarget: renameTarget,
                twoFactor: { [weak self] kind in
                    guard let self, !scheduled else { throw AppleIDError.twoFactorRejected }
                    return try await self.requestTwoFactor(kind)
                }) { [weak self] stage in
                Task { @MainActor [weak self] in
                    if let self, self.busy {
                        self.message = signingStageDescription(stage)
                        self.messageFailed = false
                    }
                }
            }
            let receipt = outcome.receipt
            if renewSelf {
                record(signCopy("已提交安装，重新打开紫序后核对有效期。", "Install submitted. Reopen LilaShift to verify expiry."))
            } else {
                // Wording follows the install kind decided
                // before the task: first install, ordinary
                // upgrade, or same-version renewal. Records
                // are keyed by the installed identifier, which
                // is the renamed one after a rename install.
                let previous = overview.signedApps.first(
                    where: { $0.bundleID == outcome.bundleID })
                let kindText: String
                if isRenewal {
                    kindText = signCopy("续签完成，设备已回读安装版本 ", "Renewed; device reports installed version ")
                } else if let previous,
                          previous.version != receipt.version || previous.build != receipt.build {
                    kindText = signCopy("升级完成，设备已回读安装版本 ", "Upgraded; device reports installed version ")
                } else if previous != nil {
                    kindText = signCopy("重新安装完成，设备已回读安装版本 ", "Reinstalled; device reports installed version ")
                } else {
                    kindText = signCopy("安装完成，设备已回读安装版本 ", "Installed; device reports installed version ")
                }
                await readOverview()
                let expiry = overview.signedApps.first(
                    where: { $0.bundleID == outcome.bundleID })?.expiry
                let renameText = outcome.renamedFrom.map { original in
                    String(format: hubText(
                        "。已改包名：%@ → %@，设备已按新包名回读确认",
                        ". Bundle ID renamed: %@ → %@; the device readback confirmed the new identifier"),
                        original, outcome.bundleID)
                } ?? ""
                let text = kindText
                    + receipt.version + " (\(receipt.build))"
                    + renameText
                    + (expiry.map { signCopy("，签名有效期至 ", ", signing valid through ") + $0.formatted() } ?? "")
                let fullText = text + signingCacheOutcomeSuffix(outcome.cache)
                if isRenewal {
                    await worker.recordRenewal(succeeded: true, expiry: expiry)
                    await notifyResult(fullText)
                } else { record(fullText) }
            }
            await syncScheduling()
            return true
        } catch {
            let detail = signingDescription(error)
            // Failure and cancellation refresh the lists so
            // the interface never keeps showing a task or
            // record state that no longer exists. The
            // pending import itself is untouched by renewal.
            await readOverview()
            await syncScheduling()
            if renewSelf {
                await worker.recordRenewal(succeeded: false, expiry: nil)
                let text = signCopy("紫序续签失败 · ", "Renewal failed · ") + detail
                if scheduled, !shouldNotifyFailure(
                    id: SigningPolicy.aurora, expiry: overview.installed?.expiry) {
                    record(text, failed: true)
                } else {
                    await notifyResult(text, failed: true)
                }
                if automatic { try? schedule() }
            } else if isRenewal, let appID {
                let text = signCopy("\(appID) 续签失败 · ", "\(appID) renewal failed · ") + detail
                let expiry = overview.signedApps
                    .first(where: { $0.bundleID == appID })?.expiry
                if scheduled, !shouldNotifyFailure(id: appID, expiry: expiry) {
                    record(text, failed: true)
                } else {
                    await notifyResult(text, failed: true)
                }
            } else { record(detail, failed: true) }
            return false
        }
    }

    /// Suspends the login flow until the user enters the verification
    /// code in the signing page.
    private func requestTwoFactor(_ kind: TwoFactorKind) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            twoFactorContinuation = continuation
            switch kind {
            case .trustedDevice:
                twoFactorPrompt = signCopy("已向你的受信任设备发送验证码，请输入 6 位数字。",
                                           "A code was sent to your trusted devices. Enter the 6 digits.")
            case .sms(let label):
                twoFactorPrompt = signCopy("已向 ", "A code was sent by SMS to ") + label
                    + signCopy(" 发送短信验证码，请输入 6 位数字。", ". Enter the 6 digits.")
            }
        }
    }

    func submitTwoFactor(_ code: String) {
        twoFactorPrompt = nil
        twoFactorContinuation?.resume(returning: code)
        twoFactorContinuation = nil
    }

    func cancelTwoFactor() {
        twoFactorPrompt = nil
        twoFactorContinuation?.resume(throwing: AppleIDError.twoFactorRejected)
        twoFactorContinuation = nil
    }

    /// Suspends login until the user picks a team. Only
    /// reached when several teams exist and neither an
    /// explicit choice nor the installed copy's team matches.
    private func requestTeamChoice(_ teams: [AppleTeam]) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            teamContinuation = continuation
            teamChoices = teams
        }
    }

    func submitTeamChoice(_ teamID: String) {
        teamChoices = nil
        teamContinuation?.resume(returning: teamID)
        teamContinuation = nil
    }

    func cancelTeamChoice() {
        teamChoices = nil
        teamContinuation?.resume(throwing: AppleIDError.teamChoiceRequired)
        teamContinuation = nil
    }

    /// Renewal-centre "check environment": re-reads the
    /// installed package, material, pairing and reminder
    /// state and reports what was actually measured.
    func checkEnvironment() async {
        guard !busy else {
            record(signingDescription(DVTInstallError.alreadyInProgress), failed: true)
            return
        }
        let error = await readOverview()
        if let error { record(error); return }
        if alerts {
            do { try await permission(prompt: false); try await syncReminder(); deliveryWarning = "" }
            catch { deliveryWarning = signingDescription(error) }
        }
        let variantText = overview.variant.map {
            $0 == .free ? signCopy("Free 包（无隧道扩展）", "Free package (no tunnel extension)")
                        : signCopy("Full 包（含隧道扩展）", "Full package (with tunnel extension)")
        } ?? signCopy("未识别安装包形状", "Package shape not recognised")
        let channel = overview.installChannelPaired
            ? signCopy("安装通道已配对", "Install channel paired")
            : signCopy("安装通道未配对", "Install channel not paired")
        let material = overview.certificateExpiry != nil
            ? signCopy("签名资料已保存", "Signing material saved")
            : signCopy("尚未保存签名资料", "No signing material saved")
        record(signCopy("环境检查：", "Environment: ") + variantText + " · " + channel
               + " · " + material)
    }

    func loginAppleID(username: String, password: String, deviceUDID: String, server: String) async -> Bool {
        guard !busy else {
            record(signingDescription(DVTInstallError.alreadyInProgress), failed: true)
            return false
        }
        busy = true
        defer { busy = false; cancelTwoFactor(); cancelTeamChoice() }
        message = signCopy("正在登录 Apple ID…", "Signing in to Apple ID…")
        do {
            let outcome = try await worker.configureAppleID(
                username: username, password: password, deviceUDID: deviceUDID, server: server,
                twoFactor: { [weak self] kind in
                    guard let self else { throw AppleIDError.twoFactorRejected }
                    return try await self.requestTwoFactor(kind)
                },
                chooseTeam: { [weak self] teams in
                    guard let self else { throw AppleIDError.teamChoiceRequired }
                    return try await self.requestTeamChoice(teams)
                },
                progress: { [weak self] stage in
                    Task { @MainActor [weak self] in
                        guard let self, self.busy else { return }
                        switch stage {
                        case "anisette":
                            self.message = signCopy("正在连接 anisette 服务器…", "Contacting anisette server…")
                        case "anisette-modern":
                            self.message = signCopy("苹果拒绝了旧机器身份，正在换新身份重试一次…", "Apple rejected the old machine identity; retrying once with a newer one…")
                        case "grandslam":
                            self.message = signCopy("正在登录 Apple ID…", "Signing in to Apple ID…")
                        case "token":
                            self.message = signCopy("正在获取开发者令牌…", "Fetching developer token…")
                        case "developer":
                            self.message = signCopy("正在申请证书和描述文件…", "Requesting certificate and profiles…")
                        case "team":
                            self.message = signCopy("请选择要使用的团队…", "Choose a team…")
                        default:
                            // Keep arbitrary service text out of presentation and history.
                            break
                        }
                    }
                })
            let overviewError = await readOverview()
                ?? (overview.appleIDUsername == username && overview.appleIDTeam != nil
                    && overview.appleIDTeamIsFree == outcome.teamIsFree
                    ? nil : signingDescription(SigningLocalError.readback))
            let groupNote = outcome.appGroupGranted ? ""
                : signCopy("注意：描述文件未授予共享 App Group，分享扩展的共享收件箱不可用，可改用文件选择器导入。",
                           " Note: profiles grant no shared App Group, so the share inbox is unavailable; use the file picker instead.")
            // Renewal wording follows the measured
            // capability of the saved material for this
            // package shape, not the team type alone.
            let teamText = outcome.teamIsFree
                ? signCopy("免费个人团队", "free personal team")
                : signCopy("付费团队", "paid team")
            let successText: String
            if overview.capabilities?.selfRenewal == true {
                successText = signCopy("Apple ID 登录成功（\(teamText)），证书和描述文件已保存。现在可以签名其他应用并续签当前安装包。",
                                       "Apple ID signed in (\(teamText)). Certificate and profiles saved. Other apps can be signed and this package can renew.")
            } else if outcome.teamIsFree && overview.variant == .full {
                successText = signCopy("Apple ID 登录成功（免费个人团队），证书和描述文件已保存。现在可以签名其他应用；当前是 Full 包，免费团队没有 packet-tunnel 权限，无法续签 Full 本身，请改用 Free 包或付费团队资料。",
                                       "Apple ID signed in (free personal team). Certificate and profiles saved. Other apps can be signed; this is the Full package and a free team has no packet-tunnel grant, so Full itself cannot renew with it. Use the Free package or paid-team material.")
            } else {
                successText = signCopy("Apple ID 登录成功（\(teamText)），证书和描述文件已保存。现在可以签名其他应用；当前保存的资料尚不能续签本机安装包，请在证书能力检测页查看缺少的授予项。",
                                       "Apple ID signed in (\(teamText)). Certificate and profiles saved. Other apps can be signed; the saved material cannot renew this package yet — see the capability check for the missing grants.")
            }
            let saveOutcome = signingSaveOutcome(
                success: successText + groupNote,
                overviewError: overviewError)
            record(saveOutcome.message)
            if saveOutcome.ok {
                disableAuto()
                await syncScheduling()
            }
            return saveOutcome.ok
        } catch {
            record(signingDescription(error))
            return false
        }
    }

    func forgetAppleID() async {
        guard !busy else {
            record(signingDescription(DVTInstallError.alreadyInProgress), failed: true)
            return
        }
        do {
            try await worker.forgetAppleID()
            let overviewError = await readOverview()
                ?? (overview.appleIDUsername == nil ? nil : signingDescription(SigningLocalError.readback))
            let outcome = signingSaveOutcome(
                success: signCopy("已删除本机保存的 Apple ID 登录资料。证书和描述文件仍保留。",
                                  "Saved Apple ID sign-in removed. Certificate and profiles kept."),
                overviewError: overviewError)
            record(outcome.message)
            await syncScheduling()
        } catch { record(signingDescription(error)) }
    }

    /// Clears material, records, caches and pending import
    /// together with every piece of signing state that
    /// referred to them: automatic scheduling, reminders,
    /// retry/failure markers, background outcome and the
    /// last result. The reminder lead preference is kept.
    func forget() async {
        guard !busy else {
            record(signingDescription(DVTInstallError.alreadyInProgress), failed: true)
            return
        }
        do {
            try await worker.forget()
        } catch {
            record(signingDescription(error))
            await readOverview()
            return
        }
        disableAuto()
        alerts = false
        defaults.set(false, forKey: Self.alertKey)
        await removeAllReminders()
        for key in defaults.dictionaryRepresentation().keys
        where key.hasPrefix("aurora.signing.") && key != Self.leadKey {
            defaults.removeObject(forKey: key)
        }
        deliveryWarning = ""
        lastBackgroundAt = nil
        lastBackgroundSucceeded = nil
        lastBackgroundError = ""
        message = ""
        await readOverview()
    }
}
