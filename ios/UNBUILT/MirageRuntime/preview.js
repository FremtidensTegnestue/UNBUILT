"use strict";

const options = new TextEncoder().encode('{"sections":["objects"],"fields":["bbox","score"]}\0');
const resultCapacity = 64 * 1024;
let runtime;

async function bundleBytes(path) {
    const response = await fetch(path);
    if (!response.ok) throw new Error("Missing Mirage resource " + path);
    return new Uint8Array(await response.arrayBuffer());
}

async function loadMirage() {
    const [wasmBinary, weights] = await Promise.all([
        bundleBytes("cactus.wasm"),
        bundleBytes("mirage.cact")
    ]);
    const cactus = await createCactus({ wasmBinary });
    const address = cactus._malloc(weights.length);
    if (!address) throw new Error("Mirage allocation failed");
    try {
        cactus.HEAPU8.set(weights, address);
        if (cactus._cactus_load(address, BigInt(weights.length)) < 0 || (cactus._cactus_models() & 4) === 0) {
            throw new Error(cactus.UTF8ToString(cactus._cactus_last_error()) || "Mirage model load failed");
        }
    } finally {
        cactus._free(address);
    }
    return cactus;
}

function describeRGB(cactus, rgb, width, height) {
    const imageAddress = cactus._malloc(rgb.length);
    const optionsAddress = cactus._malloc(options.length);
    const resultAddress = cactus._malloc(resultCapacity);
    try {
        if (!imageAddress || !optionsAddress || !resultAddress) throw new Error("Mirage allocation failed");
        cactus.HEAPU8.set(rgb, imageAddress);
        cactus.HEAPU8.set(options, optionsAddress);
        const status = cactus._cactus_describe(imageAddress, width, height, optionsAddress, 0, 0,
                                               resultAddress, resultCapacity);
        if (status < 0) throw new Error(cactus.UTF8ToString(cactus._cactus_last_error()) || "Mirage inference failed");
        return cactus.UTF8ToString(resultAddress, resultCapacity);
    } finally {
        cactus._free(imageAddress);
        cactus._free(optionsAddress);
        cactus._free(resultAddress);
    }
}

async function describeFrame(jpeg) {
    runtime ??= loadMirage().catch(error => {
        runtime = undefined;
        throw error;
    });
    const cactus = await runtime;
    const image = new Image();
    image.src = "data:image/jpeg;base64," + jpeg;
    await image.decode();
    const width = image.naturalWidth;
    const height = image.naturalHeight;
    if (!width || !height || Math.max(width, height) > 640) throw new Error("Invalid Mirage frame size");

    const canvas = document.createElement("canvas");
    canvas.width = width;
    canvas.height = height;
    const context = canvas.getContext("2d", { willReadFrequently: true });
    context.drawImage(image, 0, 0);
    const rgba = context.getImageData(0, 0, width, height).data;
    const rgb = new Uint8Array(width * height * 3);
    for (let source = 0, target = 0; source < rgba.length; source += 4) {
        rgb[target++] = rgba[source];
        rgb[target++] = rgba[source + 1];
        rgb[target++] = rgba[source + 2];
    }
    return describeRGB(cactus, rgb, width, height);
}
