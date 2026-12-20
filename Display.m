// Optional display helper. The host owns stdin. Restore geometry before releasing the display.
#import <Cocoa/Cocoa.h>
#import <ApplicationServices/ApplicationServices.h>
@protocol PalmVirtual
- (id)initWithDescriptor:(id)desc;
- (id)initWithWidth:(NSUInteger)width height:(NSUInteger)height refreshRate:(double)rate;
- (BOOL)applySettings:(id)settings;
- (CGDirectDisplayID)displayID;
- (void)setDispatchQueue:(dispatch_queue_t)queue;
@end
static id makeScreen(int w,int h,BOOL anchor) {
    id d=[NSClassFromString(@"CGVirtualDisplayDescriptor") new];
    if(!d)return nil;
    [(id<PalmVirtual>)d setDispatchQueue:dispatch_get_main_queue()];
    [d setValue:(anchor?@"PalmDesk Desktop":@"PalmDesk") forKey:@"name"];
    [d setValue:@(2*w) forKey:@"maxPixelsWide"];
    [d setValue:@(2*h) forKey:@"maxPixelsHigh"];
    [d setValue:@(19527) forKey:@"vendorID"];
    [d setValue:@(107+anchor) forKey:@"productID"];
    [d setValue:@(73707+anchor) forKey:@"serialNum"];
    [d setValue:[NSValue valueWithSize:NSMakeSize(w*.24,h*.24)] forKey:@"sizeInMillimeters"];
    id<PalmVirtual> screen=[(id<PalmVirtual>)[NSClassFromString(@"CGVirtualDisplay") alloc] initWithDescriptor:d];
    id settings=[NSClassFromString(@"CGVirtualDisplaySettings") new];
    id mode=[(id<PalmVirtual>)[NSClassFromString(@"CGVirtualDisplayMode") alloc] initWithWidth:w height:h refreshRate:60];
    if(!mode || !settings || !screen)return nil;
    [settings setValue:@(!anchor) forKey:@"hiDPI"];
    [settings setValue:@[mode] forKey:@"modes"];
    return [screen applySettings:settings]?screen:nil;
}
static void waitFor(double secs){[[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:secs]];}
static CGRect frame(AXUIElementRef w){
    CGRect r=CGRectZero; CFTypeRef p=NULL,s=NULL;
    AXUIElementCopyAttributeValue(w,kAXPositionAttribute,&p);
    AXUIElementCopyAttributeValue(w,kAXSizeAttribute,&s);
    if(p){AXValueGetValue(p,kAXValueCGPointType,&r.origin); CFRelease(p);}
    if(s){AXValueGetValue(s,kAXValueCGSizeType,&r.size); CFRelease(s);}
    return r;
}
// AXSize reports its destination before WindowServer finishes animating.
static CGRect displayedFrame(CGWindowID windowID){
    @autoreleasepool{
        NSArray *list=CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionIncludingWindow,windowID));
        NSDictionary *info=list.firstObject;
        CGRect rect=CGRectZero;
        NSDictionary *bounds=info[(__bridge NSString *)kCGWindowBounds];
        if(bounds)CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)bounds,&rect);
        return rect;
    }
}
static void place(AXUIElementRef w,CGRect r){
    AXValueRef p=AXValueCreate(kAXValueCGPointType,&r.origin),s=AXValueCreate(kAXValueCGSizeType,&r.size);
    AXUIElementSetAttributeValue(w,kAXPositionAttribute,p);waitFor(.12);
    AXUIElementSetAttributeValue(w,kAXSizeAttribute,s);
    CFRelease(p); CFRelease(s);waitFor(.34);
}
static id windowFor(int pid,CGWindowID windowID,CGRect orig){
 AXUIElementRef a=AXUIElementCreateApplication(pid);

 CFTypeRef raw=NULL;
 AXUIElementCopyAttributeValue(a,kAXWindowsAttribute,&raw);
 CFRelease(a);
 NSArray *windows=CFBridgingRelease(raw);
 AXUIElementRef target=NULL;
 for(id obj in windows){
    AXUIElementRef t=(__bridge AXUIElementRef)obj;
    if(CGRectEqualToRect(frame(t),orig)){if(target)return nil;target=t;}
 }
 if(!target || orig.size.width<100 || !CGRectEqualToRect(displayedFrame(windowID),orig))return nil;
 for(NSString *key in @[@"AXFullScreen",@"AXMinimized",@"AXModal"]){
    CFTypeRef flag=NULL;
    AXUIElementCopyAttributeValue(target,(__bridge CFStringRef)key,&flag);
    if([CFBridgingRelease(flag) boolValue])return nil;
 }
 return (__bridge id)target;
}
// AX can finish synchronously. Avoid sleeping through a completed move.
static void quickPlace(AXUIElementRef w,CGRect r,CGWindowID win){
    AXValueRef p=AXValueCreate(kAXValueCGPointType,&r.origin),s=AXValueCreate(kAXValueCGSizeType,&r.size);
    // With enhanced UI enabled, AppKit can animate position and size for
    // a quarter second each. Scope the change to these two AX writes only.
    pid_t pid=0;
    AXUIElementGetPid(w,&pid);
    AXUIElementRef app=pid>0?AXUIElementCreateApplication(pid):NULL;
    CFTypeRef old=NULL;
    CFStringRef attr=CFSTR("AXEnhancedUserInterface");
    BOOL enhanced=app && AXUIElementCopyAttributeValue(app,attr,&old)==kAXErrorSuccess && old && CFEqual(old,kCFBooleanTrue);
    @try{
        if(enhanced)AXUIElementSetAttributeValue(app,attr,kCFBooleanFalse);
        AXUIElementSetAttributeValue(w,kAXPositionAttribute,p);
        AXUIElementSetAttributeValue(w,kAXSizeAttribute,s);
    }@finally{
        // Some apps report an AX error despite applying the value.
        if(enhanced)AXUIElementSetAttributeValue(app,attr,old);
        if(old)CFRelease(old);
        if(app)CFRelease(app);
    }
    CFRelease(p);CFRelease(s);
    CGRect previous=CGRectZero;
    int stable=0;
    for(int i=0;i<32;i++){
        waitFor(.012);
        CGRect current=displayedFrame(win);
        if(CGRectEqualToRect(current,r))break;
        stable=CGRectEqualToRect(previous,current)?stable+1:0;
        if(stable>=4 && CGRectEqualToRect(current,frame(w)))break;
        previous=current;
    }
}
int main(int argc,char **argv){ @autoreleasepool{
 BOOL standby=argc==2 && !strcmp(argv[1],"--standby");
 if(!standby && argc!=10)return 2;
 CGWindowID windowID=standby?0:(CGWindowID)strtoul(argv[9],NULL,10);
 BOOL local=!standby && !strcmp(argv[8],"local");
 [NSApplication sharedApplication];
 BOOL fast=standby || !strcmp(argv[8],"phone");
 CGRect orig=standby?CGRectZero:CGRectMake(atoi(argv[2]),atoi(argv[3]),atoi(argv[4]),atoi(argv[5]));
 __attribute__((objc_precise_lifetime)) id held=standby?nil:windowFor(atoi(argv[1]),windowID,orig);
 AXUIElementRef target=(__bridge AXUIElementRef)held;
 if(!target && !standby)return 3;
 int width=standby?440:atoi(argv[6]),height=standby?905:atoi(argv[7]);
 CGDirectDisplayID original=CGMainDisplayID();
 CGRect primary=CGDisplayBounds(original);
 BOOL fallback=CGDisplayModelNumber(original)==0x76697274;
 __attribute__((objc_precise_lifetime)) id<PalmVirtual> anchor=nil;
 if(local){
    Boolean writable=false;
    AXUIElementIsAttributeSettable(target,kAXSizeAttribute,&writable);
    if(!writable)return 4;
 }
 CGRect test=orig;test.size=CGSizeMake(width,height);
 __attribute__((objc_precise_lifetime)) id<PalmVirtual> screen=nil;
 @try{
    if(local){
     // Keep the same AX window and the initial geometry for the entire lease.
     CGRect usable=CGDisplayBounds(original);
     CGFloat top=CGRectGetMaxY(usable);
     for(NSScreen *monitor in NSScreen.screens){
      NSRect visible=monitor.visibleFrame;
      CGRect candidate=CGRectMake(visible.origin.x,top-NSMaxY(visible),visible.size.width,visible.size.height);
      if(CGRectContainsPoint(candidate,CGPointMake(CGRectGetMidX(orig),CGRectGetMidY(orig)))){usable=candidate;break;}
     }
     usable=CGRectInset(usable,12,12);
     char line[64];
     do{
      test.size.width=MIN(width,usable.size.width);
      test.size.height=MIN(height,usable.size.height);
      test.origin.x=MAX(usable.origin.x,MIN(orig.origin.x,CGRectGetMaxX(usable)-test.size.width));
      test.origin.y=MAX(usable.origin.y,MIN(orig.origin.y,CGRectGetMaxY(usable)-test.size.height));
      place(target,test);
      if(!CGRectEqualToRect(frame(target),test))place(target,test);
      CGRect actual=frame(target);
      if(actual.size.width<60||actual.size.height<40)return 4;
      if(!CGRectContainsRect(usable,actual)){
       actual.origin.x=MAX(usable.origin.x,MIN(actual.origin.x,CGRectGetMaxX(usable)-actual.size.width));
       actual.origin.y=MAX(usable.origin.y,MIN(actual.origin.y,CGRectGetMaxY(usable)-actual.size.height));
       place(target,actual);
      }
      printf("ready local\n");fflush(stdout);
     }while(fgets(line,sizeof(line),stdin) && sscanf(line,"%d %d",&width,&height)==2 && width>0 && height>0);
     return 0;
    }
    // On headless Macs the first display replaces the system placeholder.
    // Keep a matching 1x desktop alive until after the 2x screen is gone.
    if(fallback){
        uint32_t count=0;
        if(CGGetOnlineDisplayList(0,NULL,&count)!=kCGErrorSuccess||count!=1||
           NSScreen.mainScreen.backingScaleFactor!=1||primary.size.width>4096||primary.size.height>2160)return 7;
        @autoreleasepool{anchor=makeScreen(primary.size.width,primary.size.height,YES);}
        if(!anchor)return 6;
        if(fast){
            for(int i=0;i<45;i++){
                waitFor(.025);
                if(i>=5 && CGMainDisplayID()==[anchor displayID] && CGRectEqualToRect(CGDisplayBounds(CGMainDisplayID()),primary))break;
            }
        }else waitFor(.8);
        original=[anchor displayID];
    }
    int sw=0,sh=0;
    BOOL fresh=YES;
    char line[180];
    do{
        if(CGMainDisplayID()!=original||!CGRectEqualToRect(CGDisplayBounds(original),primary))return 7;
        if(width>1920||height>1920||width<120||height<120)return 5;
        // Both orientations share one desktop. Never move the window back through
        // the user's main screen during a rotation.
        BOOL rotating=!fresh;
        if(!screen){
            int side=MAX(1440,MAX(width,height));
            sw=MIN(2048,MAX(side,(int)ceil(orig.size.width))+200);
            // Reserve room for a second portrait resize after learning the app's minimum width.
            sh=height>width ? 2048 : MIN(2048,MAX(side,(int)ceil(orig.size.height))+180);
            if(fast)sw=sh=2048;
            @autoreleasepool{screen=makeScreen(sw,sh,NO);}
            if(!screen)return 6;
            if(fast){
                for(int i=0;i<45;i++){
                    waitFor(.025);
                    CGRect bounds=CGDisplayBounds([screen displayID]);
                    if(i>=5 && CGDisplayIsActive([screen displayID]) && bounds.size.width==sw && bounds.size.height==sh && !CGRectIntersectsRect(primary,bounds))break;
                }
            }else waitFor(.8);
        }
        CGDirectDisplayID did=[screen displayID];
        CGRect r=CGDisplayBounds(did);
        if(CGMainDisplayID()!=original||!CGRectEqualToRect(CGDisplayBounds(original),primary)||
           !CGDisplayIsActive(did)||CGDisplayIsMain(did)||CGDisplayIsInMirrorSet(did)||
           r.size.width!=sw||r.size.height!=sh)return 7;
        // Both a new standby helper and a parked one wait with no AX target.
        if(!target){
            if(!fgets(line,sizeof(line),stdin))break;
            int pid,x,y,w,h;
            if(sscanf(line,"next %d %u %d %d %d %d %d %d",&pid,&windowID,&x,&y,&w,&h,&width,&height)!=8)return 2;
            orig=CGRectMake(x,y,w,h);
            held=windowFor(pid,windowID,orig);
            target=(__bridge AXUIElementRef)held;
            if(!target)return 3;
            if(width>1920||height>1920||width<120||height<120)return 5;
            if(CGMainDisplayID()!=original || !CGRectEqualToRect(CGDisplayBounds(original),primary) ||
               !CGRectEqualToRect(CGDisplayBounds(did),r))return 7;
        }
        test=CGRectMake(r.origin.x+80,r.origin.y+48,width,height);
        if(rotating){
            AXValueRef size=AXValueCreate(kAXValueCGSizeType,&test.size);
            AXUIElementSetAttributeValue(target,kAXSizeAttribute,size);
            CFRelease(size);
            // AppKit may animate AXSize. Resume capture only after the final frame.
            CGSize previous=CGSizeZero;
            int stable=0;
            for(int i=0;i<32;i++){
                waitFor(.016);
                CGSize current=displayedFrame(windowID).size;
                if(CGSizeEqualToSize(current,test.size))break;
                stable=CGSizeEqualToSize(previous,current)?stable+1:0;
                if(i>=8 && stable>=4)break;
                previous=current;
            }
        }else if(fast)quickPlace(target,test,windowID);
        else place(target,test);
        CGRect actual=frame(target);
        if(!rotating&&!CGRectEqualToRect(actual,test) && (!fast || !CGPointEqualToPoint(actual.origin,test.origin) || !CGRectContainsRect(r,actual) || actual.size.width<width-2 || actual.size.height<height-2)){place(target,test);actual=frame(target);}
        if(!CGRectContainsRect(r,actual)){
            actual.origin=CGPointMake(r.origin.x,r.origin.y+36);
            place(target,actual);actual=frame(target);
        }
        if(actual.size.width<60||actual.size.height<40||!CGRectContainsRect(r,actual)||CGMainDisplayID()!=original)return 8;
        // The AX frame can reach its destination before WindowServer finishes moving it.
        for(int i=0;i<70 && !CGRectEqualToRect(displayedFrame(windowID),actual);i++)waitFor(.03);
        if(!CGRectEqualToRect(displayedFrame(windowID),actual))return 8;
        // Moving to a newly created display can leave another window above
        // the selected app. Raise only on entry. Never redirect a blocked tap.
        if(fresh) AXUIElementPerformAction(target,kAXRaiseAction);
        printf("ready %d %d\n",sw,sh);fflush(stdout);
        if(!fgets(line,sizeof(line),stdin))break;
        fresh=NO;
        if(fast && !strcmp(line,"park\n")){
            quickPlace(target,orig,windowID);
            if(!CGRectEqualToRect(frame(target),orig))place(target,orig);
            if(!CGRectEqualToRect(frame(target),orig))return 8;
            // No capture, input target or old AX reference survives between leases.
            target=NULL;held=nil;
            puts("parked");fflush(stdout);
            fresh=YES;
        }else if(sscanf(line,"%d %d",&width,&height)!=2)break;
    }while(1);
 }@catch(NSException *e){return 9;}
 @finally{
    if(target)place(target,orig);
    if(screen){screen=nil;waitFor(.65);}
    if(anchor){anchor=nil;waitFor(.75);}
    if(target && !CGRectEqualToRect(frame(target),orig))place(target,orig);
 }
 return 0;
}}
