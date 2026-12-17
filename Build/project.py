"""Generate the Xcode project deterministically, without a package manager."""
from pathlib import Path
import hashlib,json,sys
base=Path(__file__).resolve().parent.parent
def oid(value):return hashlib.sha256(value.encode()).hexdigest()[:24].upper()
def group(items):return '( '+''.join(str(i)+', ' for i in items)+')'
def tag(value):return json.dumps(value,ensure_ascii=False)
def settings(opts):return '{ '+' '.join(f'{k} = {tag(v)};' for k,v in opts.items())+' }'
objects={}
def entry(key,isa,fields):
    ident=oid(key)
    assert ident not in objects
    objects[ident]=f'{ident} = {{isa = {isa}; {fields}}};'
    return ident
def reference(path,kind):
    return entry(path,'PBXFileReference','lastKnownFileType = '+kind+'; path = '+tag(path)+'; sourceTree = SOURCE_ROOT; ')
def build(path):
    return entry('build:'+path,'PBXBuildFile','fileRef = '+oid(path)+'; ')
files=sorted(str(p.relative_to(base).as_posix()) for p in (base/'Sources').glob('*.swift'))
inputs=[reference(p,'sourcecode.swift') for p in files]
code=[build(p) for p in files]
plist=reference('Support/Info.plist','text.plist.xml')
privacy=reference('Support/PrivacyInfo.xcprivacy','text.xml')
assets=[build('Support/PrivacyInfo.xcprivacy')]
product=entry('product','PBXFileReference','explicitFileType = wrapper.application; includeInIndex = 0; path = Atlas.app; sourceTree = BUILT_PRODUCTS_DIR; ')
products=entry('products','PBXGroup',f'children = ({product},); name = Products; sourceTree = "<group>"; ')
root=entry('root','PBXGroup',f'children = {group(inputs+[privacy,plist,products])}; sourceTree = "<group>"; ')
phases=[]
for name,items in [('Sources',code),('Frameworks',[]),('Resources',assets)]:
    phases.append(entry(name,'PBX'+name+'BuildPhase',f'buildActionMask = 2147483647; files = {group(items)}; runOnlyForDeploymentPostprocessing = 0; '))
proj=dict(CLANG_ENABLE_MODULES="YES",CLANG_ENABLE_OBJC_ARC="YES",IPHONEOS_DEPLOYMENT_TARGET="17.0",
          SDKROOT="iphoneos",SUPPORTED_PLATFORMS="iphoneos iphonesimulator",SWIFT_VERSION="5.0",
          DEBUG_INFORMATION_FORMAT="dwarf",SWIFT_STRICT_CONCURRENCY="minimal",ENABLE_USER_SCRIPT_SANDBOXING="YES")
app=dict(PRODUCT_BUNDLE_IDENTIFIER="org.studyatlas.mobile",PRODUCT_NAME="Atlas",SWIFT_EMIT_LOC_STRINGS="NO",
         INFOPLIST_FILE="Support/Info.plist",GENERATE_INFOPLIST_FILE="NO",CURRENT_PROJECT_VERSION="5",
         MARKETING_VERSION="1.0.1",TARGETED_DEVICE_FAMILY="1",SUPPORTS_MACCATALYST="NO",ENABLE_PREVIEWS="NO",
         LD_RUNPATH_SEARCH_PATHS="$(inherited) @executable_path/Frameworks",OTHER_LDFLAGS="-lsqlite3",ENABLE_DEBUG_DYLIB="NO")
for name,opts in [('project',proj),('target',app)]:
    cfgs=[]
    for config in ['Debug','Release']:
        cfg={**opts}
        if name=='target':
            cfg.update(SWIFT_OPTIMIZATION_LEVEL="-Onone" if config=='Debug' else "-O",
                       SWIFT_COMPILATION_MODE="wholemodule" if config=='Release' else "singlefile")
        cfgs.append(entry(name+config,'XCBuildConfiguration',f'buildSettings = {settings(cfg)}; name = {config}; '))
    entry(name+'List','XCConfigurationList',f'buildConfigurations = {group(cfgs)}; defaultConfigurationIsVisible = 0; defaultConfigurationName = Release; ')
target=entry('app','PBXNativeTarget',f'buildConfigurationList = {oid("targetList")}; buildPhases = {group(phases)}; buildRules = (); dependencies = (); name = Atlas; productName = Atlas; productReference = {product}; productType = "com.apple.product-type.application"; ')
p=entry('project','PBXProject',f'attributes = {{ BuildIndependentTargetsInParallel = YES; }}; buildConfigurationList = {oid("projectList")}; compatibilityVersion = "Xcode 14.0"; developmentRegion = "zh-Hans"; hasScannedForEncodings = 0; knownRegions = ("zh-Hans", en, Base,); mainGroup = {root}; productRefGroup = {products}; projectDirPath = ""; projectRoot = ""; targets = ({target},); ')
contents="// !$*UTF8*$!\n{\narchiveVersion = 1;\nclasses = {};\nobjectVersion = 56;\nobjects = {\n"+'\n'.join(objects.values())+"\n};\nrootObject = "+p+";\n}\n"
dest=base/'Atlas.xcodeproj/project.pbxproj'
if '--verify' in sys.argv:
    assert contents==dest.read_text(encoding='utf8'), "Run python3 Build/project.py first"
else:
    dest.parent.mkdir(exist_ok=True)
    dest.write_text(contents,encoding='utf8')
print('Xcode project',len(files),'sources')
