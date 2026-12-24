import { common } from '@kit.AbilityKit';
import { webview } from '@kit.ArkWeb';
import { NativeBridge } from '../services/NativeBridge';

const ROOT_PAGE: string = 'resource://rawfile/index.html';
const BRIDGE_PERMISSION: string =
  '{"javascriptProxyPermission":{"urlPermissionList":[{"scheme":"resource","host":"rawfile","port":"","path":""}]}}';

@Entry
@Component
struct Index {
  private controller: webview.WebviewController = new webview.WebviewController();
  private bridge: NativeBridge = new NativeBridge(
    this.controller, () => this.getUIContext().getHostContext() as common.UIAbilityContext
  );
  private surface: XComponentController = new XComponentController();
  private handlingBack: boolean = false;

  onBackPress(): boolean {
    if (!this.handlingBack) {
      this.handleBack();
    }
    return true;
  }

  private async handleBack(): Promise<void> {
    this.handlingBack = true;
    try {
      let handled = false;
      try {
        const answer = await this.controller.runJavaScript(
          'typeof window.nativeBack === "function" && Boolean(window.nativeBack())'
        );
        handled = answer === 'true';
      } catch {
        // If the page is still loading, back leaves the scanner.
      }
      if (!handled) {
        const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
        await context.moveAbilityToBackground();
      }
    } finally {
      this.handlingBack = false;
    }
  }

  onPageShow(): void {
    this.bridge.show();
  }

  onPageHide(): void {
    this.bridge.hide();
  }

  aboutToDisappear(): void {
    this.bridge.detach();
    try {
      this.controller.deleteJavaScriptRegister('AccessionNative');
    } catch {
      // The Web component may already be detached.
    }
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      XComponent({ type: XComponentType.SURFACE, controller: this.surface })
        .width('100%')
        .height('100%')
        .hitTestBehavior(HitTestMode.None)
        .onAreaChange((_old: Area, area: Area) => {
          const ui = this.getUIContext();
          this.bridge.layout(this.surface, ui.vp2px(Number(area.width)), ui.vp2px(Number(area.height)));
        })
      Web({ src: $rawfile('index.html'), controller: this.controller })
        .width('100%')
        .height('100%')
        .backgroundColor(Color.Transparent)
        .javaScriptAccess(true)
        .domStorageAccess(true)
        .fileAccess(false)
        .javaScriptProxy({
          object: this.bridge,
          name: 'AccessionNative',
          methodList: ['pick', 'exportCsv', 'startLive', 'stopLive', 'nextFrame', 'startSmooth', 'setLiveCrop'],
          controller: this.controller,
          permission: BRIDGE_PERMISSION
        })
        .onLoadIntercept((event) => {
          if (!event) {
            return true;
          }
          const url = event.data.getRequestUrl();
          return url !== ROOT_PAGE && !url.startsWith(ROOT_PAGE + '#');
        })
    }
    .width('100%')
    .height('100%')
    .clip(true)
  }
}

