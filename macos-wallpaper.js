// Edit the macOS wallpaper store so one picture is used on every Space and
// display, including the ones created later. Used by index.sh.
//
//   osascript -l JavaScript macos-wallpaper.js write STORE PICTURE
//   osascript -l JavaScript macos-wallpaper.js check STORE PICTURE
//
// "check" fails unless the store still holds what "write" put there.
//
// The store (~/Library/Application Support/com.apple.wallpaper/Store/Index.plist,
// macOS 14+) is not documented by Apple. No public API reaches the Spaces that
// are not on screen, and setting a picture with System Events or NSWorkspace
// gives every Space its own entry, which turns "Show on all Spaces" off.
ObjC.import('Foundation');

const BINARY_PLIST = 200; // NSPropertyListBinaryFormat_v1_0
const MUTABLE = 2; // NSPropertyListMutableContainersAndLeaves

const parse = (data) => $.NSPropertyListSerialization.propertyListWithDataOptionsFormatError(data, MUTABLE, null, null);
const serialize = (plist) => $.NSPropertyListSerialization.dataWithPropertyListFormatOptionsError(plist, BINARY_PLIST, 0, null);

function dict(entries) {
    const result = $.NSMutableDictionary.dictionary;
    for (const [key, value] of Object.entries(entries)) result.setObjectForKey(value, key);
    return result;
}

function readStore(path) {
    const data = $.NSData.dataWithContentsOfFile(path);
    if (data.isNil()) throw new Error('Cannot read ' + path);
    const store = parse(data);
    if (store.isNil() || store.objectForKey('AllSpacesAndDisplays').isNil()) {
        throw new Error('Unknown wallpaper store layout: ' + path);
    }
    return store;
}

// The "Desktop" entry macOS itself writes for a picture
function desktopEntry(url) {
    const choice = dict({
        Configuration: serialize(dict({ type: 'imageFile', url: dict({ relative: url }) })),
        Files: $.NSMutableArray.array,
        Provider: 'com.apple.wallpaper.choice.image',
    });
    return dict({
        Content: dict({
            Choices: $.NSMutableArray.arrayWithObject(choice),
            EncodedOptionValues: '$null',
            Shuffle: '$null',
        }),
        LastSet: $.NSDate.date,
        LastUse: $.NSDate.date,
    });
}

function write(path, url) {
    const store = readStore(path);
    if (store.objectForKey('SystemDefault').isNil()) store.setObjectForKey(dict({}), 'SystemDefault');

    // AllSpacesAndDisplays is the "Show on all Spaces" entry, SystemDefault the
    // fallback. Their other keys (Idle: the screen saver) are kept.
    for (const key of ['AllSpacesAndDisplays', 'SystemDefault']) {
        const node = store.objectForKey(key);
        node.setObjectForKey(desktopEntry(url), 'Desktop');
        node.setObjectForKey('individual', 'Type');
    }
    // Drop the pictures set for a single Space or display
    store.setObjectForKey(dict({}), 'Spaces');
    store.setObjectForKey(dict({}), 'Displays');

    const data = serialize(store);
    if (data.isNil() || !data.writeToFileAtomically(path, true)) throw new Error('Cannot write ' + path);
}

function check(path, url) {
    const store = readStore(path);
    for (const key of ['Spaces', 'Displays']) {
        const overrides = store.objectForKey(key);
        if (!overrides.isNil() && overrides.count > 0) throw new Error(key + ' still have their own wallpaper');
    }
    const choices = store.valueForKeyPath('AllSpacesAndDisplays.Desktop.Content.Choices');
    if (choices.isNil() || choices.count === 0) throw new Error('No wallpaper for all Spaces');
    const configuration = choices.objectAtIndex(0).objectForKey('Configuration');
    const current = configuration.isNil() ? null : parse(configuration).valueForKeyPath('url.relative').js;
    if (current !== url) throw new Error('Unexpected wallpaper for all Spaces: ' + current);
}

function run([action, path, picture]) {
    const url = $.NSURL.fileURLWithPath(picture).absoluteString.js;
    if (action === 'write') write(path, url);
    else if (action === 'check') check(path, url);
    else throw new Error('Unknown action: ' + action);
}
