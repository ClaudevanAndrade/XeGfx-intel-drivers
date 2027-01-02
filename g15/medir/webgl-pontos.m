// webgl-pontos <n>: WebGL2 num WKWebView proprio (processo de GPU so deste programa): n varyings vec4 + gl_PointCoord. Diz a cor lida ou se o contexto se perdeu. Antes da correcao, 16 derrubava o processo de GPU do WebKit e 20 dava cor errada.
#import <Cocoa/Cocoa.h>
#import <WebKit/WebKit.h>
@interface D : NSObject <WKNavigationDelegate, WKScriptMessageHandler> @end
@implementation D
- (void)userContentController:(WKUserContentController *)u didReceiveScriptMessage:(WKScriptMessage *)m { printf("%s\n", [[m.body description] UTF8String]); if ([[m.body description] hasPrefix:@"fim"]) exit(0); }
@end
int main(int c, char **v) { @autoreleasepool { setvbuf(stdout, NULL, _IONBF, 0); int n = c > 1 ? atoi(v[1]) : 16; [NSApplication sharedApplication]; [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
    WKWebViewConfiguration *k = [WKWebViewConfiguration new]; D *d = [D new]; [k.userContentController addScriptMessageHandler:d name:@"r"]; k.websiteDataStore = [WKWebsiteDataStore nonPersistentDataStore];
    WKWebView *w = [[WKWebView alloc] initWithFrame:NSMakeRect(0, 0, 128, 128) configuration:k];
    NSWindow *j = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 128, 128) styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO]; j.contentView = w; [j orderBack:nil];
    NSString *h = [NSString stringWithFormat:@"<canvas id=c width=128 height=128></canvas><script>const P=s=>webkit.messageHandlers.r.postMessage(s);try{"
        "const n=%d,cv=document.getElementById('c'),g=cv.getContext('webgl2');cv.addEventListener('webglcontextlost',()=>P('fim: CONTEXTO PERDIDO'));"
        "const e=g.getExtension('WEBGL_debug_renderer_info');P((e?g.getParameter(e.UNMASKED_RENDERER_WEBGL):'?')+' MAX_VARYING_VECTORS '+g.getParameter(g.MAX_VARYING_VECTORS));"
        "let a='#version 300 es\\nin float x;',f='#version 300 es\\nprecision highp float;out vec4 o;',b='',s='0.';for(let i=0;i<n;i++){a+='out vec4 v'+i+';';f+='in vec4 v'+i+';';b+='v'+i+'=vec4(x+'+i+'.);';s+='+v'+i+'.x'}"
        "a+='void main(){gl_Position=vec4(0,0,0,1);gl_PointSize=64.;'+b+'}';f+='void main(){o=vec4(gl_PointCoord,('+s+')/1000.,1);}';"
        "const p=g.createProgram();for(const [t,q] of [[g.VERTEX_SHADER,a],[g.FRAGMENT_SHADER,f]]){const h=g.createShader(t);g.shaderSource(h,q);g.compileShader(h);if(!g.getShaderParameter(h,g.COMPILE_STATUS))P('compila: '+g.getShaderInfoLog(h));g.attachShader(p,h)}"
        "g.bindAttribLocation(p,0,'x');g.linkProgram(p);P('ligou '+g.getProgramParameter(p,g.LINK_STATUS)+' '+g.getProgramInfoLog(p));g.useProgram(p);g.vertexAttrib1f(0,1);g.drawArrays(g.POINTS,0,1);"
        "const r=new Uint8Array(4);g.readPixels(80,64,1,1,g.RGBA,g.UNSIGNED_BYTE,r);P('cor '+Array.from(r)+' erro '+g.getError()+' perdido '+g.isContextLost());setTimeout(()=>P('fim: contexto vivo'),4000);"
        "}catch(x){P('fim: excecao '+x)}</script>", n];
    [w loadHTMLString:h baseURL:nil]; dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ puts("prazo"); exit(1); }); [NSApp run]; } }
