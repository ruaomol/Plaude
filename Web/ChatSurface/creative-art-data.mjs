import puzzle from '../../Resources/Reference/CreativeArt/ObjectPuzzle.json' with {type:'json'};
import shapes from '../../Resources/Reference/CreativeArt/ObjectShapes.json' with {type:'json'};
import camera from '../../Resources/Reference/CreativeArt/ObjectCamera.json' with {type:'json'};
import blocks from '../../Resources/Reference/CreativeArt/ObjectBlocks.json' with {type:'json'};

// Parsed source data only. build-creative-art checks each frame and still path
// against the pinned, unchanged signed-distribution modules before bundling.
export const SourceArt=Object.freeze({mg:shapes,shotcraft:camera,remocn:blocks,plugins:puzzle});
