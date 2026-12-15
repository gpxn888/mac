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
static id makeScreen(int w,int h) {
    id d=[NSClassFromString(@"CGVirtualDisplayDescriptor") new];
    if(!d)return nil;
    [(id<PalmVirtual>)d setDispatchQueue:dispatch_get_main_queue()];
    [d setValue:@"PalmDesk" forKey:@"name"];
    [d setValue:@(2*w) forKey:@"maxPixelsWide"];
    [d setValue:@(2*h) forKey:@"maxPixelsHigh"];
    [d setValue:@(19527) forKey:@"vendorID"];
    [d setValue:@(107) forKey:@"productID"];
    [d setValue:@(73707) forKey:@"serialNum"];
    [d setValue:[NSValue valueWithSize:NSMakeSize(w*.24,h*.24)] forKey:@"sizeInMillimeters"];
    id<PalmVirtual> screen=[(id<PalmVirtual>)[NSClassFromString(@"CGVirtualDisplay") alloc] initWithDescriptor:d];
    id settings=[NSClassFromString(@"CGVirtualDisplaySettings") new];
    id mode=[(id<PalmVirtual>)[NSClassFromString(@"CGVirtualDisplayMode") alloc] initWithWidth:w height:h refreshRate:60];
    if(!mode || !settings || !screen)return nil;
    [settings setValue:@1 forKey:@"hiDPI"];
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
static void place(AXUIElementRef w,CGRect r){
    AXValueRef p=AXValueCreate(kAXValueCGPointType,&r.origin),s=AXValueCreate(kAXValueCGSizeType,&r.size);
    AXUIElementSetAttributeValue(w,kAXPositionAttribute,p);waitFor(.12);
    AXUIElementSetAttributeValue(w,kAXSizeAttribute,s);
    CFRelease(p); CFRelease(s);waitFor(.34);
}
int main(int argc,char **argv){ @autoreleasepool{
 if(argc!=9)return 2;
 BOOL local=!strcmp(argv[8],"local");
 [NSApplication sharedApplication];
 AXUIElementRef a=AXUIElementCreateApplication(atoi(argv[1]));
 CGRect orig=CGRectMake(atoi(argv[2]),atoi(argv[3]),atoi(argv[4]),atoi(argv[5]));
 CFTypeRef raw=NULL;
 AXUIElementCopyAttributeValue(a,kAXWindowsAttribute,&raw);
 NSArray *windows=CFBridgingRelease(raw);
 AXUIElementRef target=NULL;
 for(id obj in windows){
    AXUIElementRef t=(__bridge AXUIElementRef)obj;
    if(CGRectEqualToRect(frame(t),orig)){if(target)return 3;target=t;}
 }
 if(!target || orig.size.width<100)return 3;
 for(NSString *key in @[@"AXFullScreen",@"AXMinimized",@"AXModal"]){
    CFTypeRef flag=NULL;
    AXUIElementCopyAttributeValue(target,(__bridge CFStringRef)key,&flag);
    if([CFBridgingRelease(flag) boolValue])return 4;
 }
 int width=atoi(argv[6]),height=atoi(argv[7]);
 CGDirectDisplayID original=CGMainDisplayID();
 if(!local && CGDisplayModelNumber(original)==0x76697274)return 7;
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
    place(target,test);
    CGRect fit=frame(target);
    if(fit.size.width<100 || fit.size.height<60)return 4;
    width=MAX(640,MAX(width,(int)ceil(fit.size.width)));
    height=MAX(720,MAX(height,(int)ceil(fit.size.height))+56);
    if(width>1920 || height>1800)return 5;

    screen=makeScreen(width,height);
    if(!screen)return 6;
    waitFor(.75);
    CGDirectDisplayID did=[screen displayID];
    CGRect r=CGDisplayBounds(did);
    fprintf(stderr,"display %d %g x %g active=%d main=%d mirror=%d\n",did,r.size.width,r.size.height,CGDisplayIsActive(did),CGDisplayIsMain(did),CGDisplayIsInMirrorSet(did));
    if(CGMainDisplayID()!=original||!CGDisplayIsActive(did)||CGDisplayIsMain(did)||CGDisplayIsInMirrorSet(did)||r.size.width!=width)return 7;
    fit.origin=CGPointMake(r.origin.x+(width-fit.size.width)/2,r.origin.y+32);
    place(target,fit);
    CGRect actual=frame(target);
    if(!CGRectContainsRect(r,actual))return 8;
    printf("ready %d %d\n",width,height);fflush(stdout);
    char c;while(read(STDIN_FILENO,&c,1)>0){}
 }@catch(NSException *e){return 9;}
 @finally{place(target,orig);screen=nil;if(!local)waitFor(.85);if(!CGRectEqualToRect(frame(target),orig))place(target,orig);}
 return 0;
}}
