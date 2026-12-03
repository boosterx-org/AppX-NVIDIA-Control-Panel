# AppX NVIDIA Control Panel

Install the original NVIDIA Control Panel AppX on x64 Windows 10/11 without Microsoft Store or WinGet. The installer downloads the package from Microsoft, verifies it, and registers it for the current Windows user.

This project does not bundle the AppX, install NVIDIA drivers, or provide an alternative version of the panel. It is not affiliated with NVIDIA or Microsoft.

## Requirements

- x64 Windows 10 or Windows 11 with Windows PowerShell 5.1 and AppX package deployment support.
- Internet access to Microsoft's catalog, delivery service, and package CDN.
- AppX Deployment Service (`AppXSvc`) must not be disabled. Windows policies must permit deployment of the signed package.
- To use the panel, you need a supported NVIDIA GPU and a compatible NVIDIA driver. The installer does not test GPU or driver compatibility.

Run the scripts from the Windows account that will use the panel. They do not request administrator privileges or install for all users. Microsoft Store, WinGet, and PowerShell 7 are not required.

## Install

1. [Download the repository ZIP](https://github.com/boosterx-org/AppX-NVIDIA-Control-Panel/archive/refs/heads/main.zip) and extract it, or clone the repository.
2. Keep `Settings.psd1`, `Scripts/`, and `Templates/` beside `Install.cmd`.
3. Run `Install.cmd` in your normal interactive Windows session.

From Command Prompt:

```bat
Install.cmd
```

To skip the final pause:

```bat
Install.cmd -NoPause
```

The installer selects the newest compatible x64 AppX listed for the configured product SKU in Microsoft's catalog. If your account already has an equal or newer version with package status reported as OK, the installer skips deployment. It still looks up, downloads, and verifies the catalog package on each run.

Use `Install.cmd` to install the panel; the internal `.ps1` files are not standalone scripts. There is no download-only mode. The launcher uses an explicit path to native Windows PowerShell and applies `ExecutionPolicy Bypass` to that process. It does not change the saved execution policy or override Group Policy.

## Uninstall

```bat
Uninstall.cmd
```

Press Y to confirm removal of the original NVIDIA Control Panel from your account. The uninstaller checks the package name, publisher, and family before removal. NVIDIA drivers, service settings, driver profiles, and other users' installations are left unchanged. If the panel is already absent, the uninstaller reports this and exits without removing anything.

## Package verification and transport

Before deployment, the installer checks:

- The catalog product's NVIDIA package name, publisher, and family.
- The package's SHA-256 against the hash obtained from the catalog over HTTPS.
- That Windows reports a valid Authenticode signature.
- The manifest's NVIDIA identity, selected version, x64 architecture, and minimum Windows version.
- That the package has no framework dependencies. If dependencies are found, installation stops without downloading them.

Catalog and FE3 metadata requests use HTTPS. The installer rejects redirects and limits response sizes. Its XML parser prohibits DTDs and external entity resolution. The scripts do not bypass TLS or signature validation, and they do not import certificates.

Microsoft FE3 can return an HTTP package URL on `tlu.dl.delivery.mp.microsoft.com`. The installer accepts HTTP only on port 80 for that configured host and the `/filestreamingservice/files/<identifier>` path pattern. Before deployment, it checks the file against the SHA-256 obtained over HTTPS and verifies its signature and manifest.

HTTP leaves the package transfer unencrypted and the download connection unauthenticated. Verification can reject an altered package, but cannot hide the transfer or prevent it from being blocked. Metadata requests always use HTTPS. An HTTPS error does not trigger a retry over HTTP.

## Configuration

[Settings.psd1](Settings.psd1) is loaded with `Import-PowerShellDataFile`. The default configuration targets the original NVIDIA Control Panel Store product `9NF8H0H7WMLT`.

| Setting | Default | Purpose |
| --- | --- | --- |
| `NvcpTimeoutMs` | `45000` | Request and stream read/write timeout in milliseconds. It does not limit total installation time. |
| `NvcpXmlLimit` | `33554432` | Limits metadata responses to 32 MiB and parsed XML documents to 33,554,432 characters. |
| `NvcpPackageLimit` | `67108864` | 64 MiB package download limit. |
| `NvcpMaxPages` | `8` | Maximum FE3 synchronization requests when resolving the package URL. |

The file also contains the expected package identity, service endpoints, SOAP compatibility values, and template location. Changing these can break requests or weaken package verification. This installer is specific to NVIDIA Control Panel; editing the configuration alone is not enough to support other Store apps. Only run scripts and configuration files that you trust.

## Logs and troubleshooting

By default, the installer saves `install.log`, `result.json`, and any downloaded package in a unique `%TEMP%\NVCPL-<identifier>` directory. The console prints the path. Failures before logging starts may leave no log or result file. Files are not automatically deleted. Check logs for local paths and deployment details before sharing them.

| Problem | What to check |
| --- | --- |
| `AppX Deployment Service is disabled` | Check your Windows service configuration or contact your administrator. The scripts do not enable or reconfigure services. A stopped service can start on demand; a disabled service cannot. |
| Deployment error such as `0x80070005` | Read the deployment error and `install.log`. Use `Get-AppxLog -ActivityId <id>` with the activity ID from the AppX error. In the VMware test, noninteractive execution failed to initialize PLM; running in the logged-in user's interactive session resolved it. Other access-denied errors can have different causes. |
| Hash, signature, or identity failure | Do not bypass the check. Review the error and investigate the download, Windows trust validation, or changed Microsoft metadata. |
| FE3 or catalog error | Check network access and system time. Changes to Microsoft's discovery service can also break requests; see the limitations below. |
| No NVIDIA desktop context-menu entry | The native menu entry comes from the NVIDIA driver's shell integration. This project does not add a replacement context menu. |
| The panel installs but does not work | Check that your NVIDIA GPU and driver are supported. Successful AppX registration does not confirm that the panel can open or work with the GPU. |

## Implementation and limitations

| File | Role |
| --- | --- |
| [Install.cmd](Install.cmd) | Launch installation with native Windows PowerShell. |
| [Uninstall.cmd](Uninstall.cmd) | Confirm and remove the current user's original panel. |
| [Scripts/AppxPackage.ps1](Scripts/AppxPackage.ps1) | Select, verify, and deploy the package. |
| [Scripts/MicrosoftStore.ps1](Scripts/MicrosoftStore.ps1) | Resolve its download URL through Microsoft FE3. |
| [Scripts/WebRequests.ps1](Scripts/WebRequests.ps1) | Check allowed endpoints and send HTTP requests with timeouts and response size limits. |
| [Templates/](Templates/) | SOAP request templates. |

Installation and removal use Microsoft's documented [`Add-AppxPackage`](https://learn.microsoft.com/en-us/powershell/module/appx/add-appxpackage) and [`Remove-AppxPackage`](https://learn.microsoft.com/en-us/powershell/module/appx/remove-appxpackage) commands. The catalog/FE3 download lookup is undocumented and has no supported public API stability guarantee.

The FE3 request profile is adapted from [StoreListings](https://github.com/mjishnu/StoreListings). It uses a Windows Update-style User-Agent, fixed historical cookie fields, a fixed SOAP expiry, and a synthetic retail device profile with `OSSkuId=48`, `ge_release`, and English locales. The profile does not reflect the computer's Windows edition, branch, language, or installed Windows Update Agent version. Which individual values the service requires has not been established. Changes need testing against FE3.

Installation and repeat installation of package `8.1.969.0` were tested in a Windows 11 VMware guest without Microsoft Store and without invoking WinGet. Windows 10 has not been tested. The guest had no NVIDIA GPU, so the tests did not cover panel functionality or NVIDIA shell integration. Uninstallation has only been tested with mocked AppX commands to check identity filtering and repeat runs; a real package removal has not been tested.

## Standards and references

The project does not claim full RFC conformance or certification.

| Reference | Application in this project |
| --- | --- |
| [RFC 9110, HTTP Semantics](https://www.rfc-editor.org/rfc/rfc9110.html) (§§ 8.6, 10.1.5) | .NET `HttpWebRequest` handles HTTP framing. SOAP requests specify their UTF-8 byte length; downloads and metadata responses are checked against the declared length when supplied. Both User-Agent strings use product-token syntax. The FE3 User-Agent identifies the client as Windows Update for compatibility. Section 10.1.5 discourages this practice; it is retained for FE3, not recommended for other clients. |
| [RFC 3986, URI Generic Syntax](https://www.rfc-editor.org/rfc/rfc3986.html) (§ 3.2) | .NET `System.Uri` parses addresses. The installer checks the parsed scheme, host, port, and userinfo. The HTTP exception also restricts the path. The Microsoft endpoint allowlist is a project security policy, not an RFC requirement. |
| [RFC 3339, Internet Timestamps](https://www.rfc-editor.org/rfc/rfc3339.html) (§ 5.6) | Generated SOAP `Created` and `currentTime` values use Gregorian UTC in `yyyy-MM-ddTHH:mm:ss.fffZ` form with invariant culture, independent of regional calendars and time separators. This is not the HTTP `Date` header format. |
| [W3C SOAP 1.2 Part 2](https://www.w3.org/TR/soap12-part2/) (§ 7 and Appendix A) | FE3 requests use SOAP 1.2 XML and `application/soap+xml; charset=utf-8`. SOAP and FE3-specific fields are not defined by the RFCs above. |

Windows and .NET handle TLS, certificate validation, HTTP message parsing, and URI parsing. The scripts do not implement these protocols themselves.

See Microsoft's [`Get-AppxLog`](https://learn.microsoft.com/en-us/powershell/module/appx/get-appxlog) reference for deployment diagnostics. Report reproducible problems through [GitHub Issues](https://github.com/boosterx-org/AppX-NVIDIA-Control-Panel/issues) with your Windows version, the exact error, and relevant log output with private information removed.

## License

The scripts use the [MIT License](LICENSE). The adapted FE3 code retains the StoreListings MIT notice in [Scripts/MicrosoftStore.ps1](Scripts/MicrosoftStore.ps1). NVIDIA Control Panel and Windows components are covered by their own licenses, not this project's MIT license.
