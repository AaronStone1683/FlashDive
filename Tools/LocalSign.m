// Build-time only. Security.framework's macOS signer SPI is not linked into FlashDive.
// No trust settings or privacy permissions are changed.
#import <Foundation/Foundation.h>
#import <Security/Security.h>

extern const CFStringRef kSecCodeSignerIdentity,kSecCodeSignerIdentifier;
extern OSStatus SecCodeSignerCreate(CFDictionaryRef,SecCSFlags,CFTypeRef *);
extern OSStatus SecCodeSignerAddSignatureWithErrors(CFTypeRef,SecStaticCodeRef,SecCSFlags,CFErrorRef *);

static void require(BOOL condition, NSString *message){
    if(!condition){fprintf(stderr,"%s\n",message.UTF8String);exit(1);}
}
static void check(OSStatus status){
    if(status) require(NO,CFBridgingRelease(SecCopyErrorMessageString(status,NULL)) ?: @"Security.framework error");
}

static void signCode(NSURL *url, NSString *identifier, SecIdentityRef identity) {
    NSDictionary *params=@{(__bridge id)kSecCodeSignerIdentity:(__bridge id)identity,
                           (__bridge id)kSecCodeSignerIdentifier:identifier};
    CFTypeRef signer=NULL;
    check(SecCodeSignerCreate((__bridge CFDictionaryRef)params,0,&signer));
    SecStaticCodeRef code=NULL;
    check(SecStaticCodeCreateWithPath((__bridge CFURLRef)url,0,&code));
    CFErrorRef failure=NULL;
    OSStatus result=SecCodeSignerAddSignatureWithErrors(signer,code,0,&failure);
    if(failure)CFShow(failure);
    check(result);
    CFRelease(code);
    CFRelease(signer);
}

int main(int argc,char **argv){@autoreleasepool{
    require(argc==4,@"LocalSign keychain certificate.der init|check|FlashDive.app");
    SecKeychainRef kc=NULL;
    check(SecKeychainOpen(argv[1],&kc));
    NSString *mode=@(argv[3]);
    NSString *file=@(argv[2]);
    if([mode isEqual:@"init"]){
        require(![[NSFileManager defaultManager] fileExistsAtPath:file],@"Certificate already exists");
        // The one-time PEM arrives by pipe. No private key is written to the build directory.
        NSData *data=[[NSFileHandle fileHandleWithStandardInput] readDataToEndOfFile];
        require(data.length>0 && data.length<32768,@"Invalid signing identity input");
        SecExternalFormat fmt=kSecFormatPEMSequence;
        SecExternalItemType type=kSecItemTypeAggregate;
        SecItemImportExportKeyParameters opts={0};
        opts.version=SEC_KEY_IMPORT_EXPORT_PARAMS_VERSION;
        NSArray *attrs=@[(__bridge id)kSecAttrIsPermanent,(__bridge id)kSecAttrIsSensitive];
        NSArray *usage=@[(__bridge id)kSecAttrCanSign];
        opts.keyAttributes=(__bridge CFArrayRef)attrs;
        opts.keyUsage=(__bridge CFArrayRef)usage;
        CFArrayRef items=NULL;
        check(SecItemImport((__bridge CFDataRef)data,NULL,&fmt,&type,0,&opts,kc,&items));
        for(id item in CFBridgingRelease(items)){
            if(CFGetTypeID((__bridge CFTypeRef)item)==SecCertificateGetTypeID()){
                NSData *der=CFBridgingRelease(SecCertificateCopyData((__bridge SecCertificateRef)item));
                require([der writeToFile:file options:NSDataWritingWithoutOverwriting error:NULL],@"Cannot save public certificate");
            }
        }
    }
    NSData *der=[NSData dataWithContentsOfFile:file];
    require(der.length>0,@"Missing public certificate");
    SecCertificateRef cert=SecCertificateCreateWithData(NULL,(__bridge CFDataRef)der);
    require(cert!=NULL,@"Invalid certificate");
    SecIdentityRef identity=NULL;
    check(SecIdentityCreateWithCertificate(kc,cert,&identity));
    SecKeyRef key=NULL;
    check(SecIdentityCopyPrivateKey(identity,&key));
    NSDictionary *a=CFBridgingRelease(SecKeyCopyAttributes(key));
    require([a[(__bridge id)kSecAttrIsExtractable] isEqual:@NO],@"A non-exportable private key is required");
    if([mode isEqual:@"init"] || [mode isEqual:@"check"]){
        puts("FlashDive signing identity available, private key non-exportable");
        return 0;
    }
    NSURL *app=[NSURL fileURLWithPath:mode isDirectory:YES];
    NSString *ident=@"dev.glide.macos.local";
    NSDictionary *info=[NSDictionary dictionaryWithContentsOfURL:[app URLByAppendingPathComponent:@"Contents/Info.plist"]];
    require([app.lastPathComponent isEqual:@"FlashDive.app"] &&
            [info[@"CFBundleIdentifier"] isEqual:ident] &&
            [info[@"CFBundleExecutable"] isEqual:@"FlashDive"],@"Unexpected app identity");
    signCode([app URLByAppendingPathComponent:@"Contents/MacOS/DiveTarget"],[ident stringByAppendingString:@".target"],identity);
    signCode(app,ident,identity);
    return 0;
}}
