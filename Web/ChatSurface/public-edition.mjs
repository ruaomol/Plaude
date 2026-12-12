import fs from 'node:fs';
import path from 'node:path';

export function isPublicEdition(resources) {
  const marker = path.join(resources, 'PublicEdition.json');
  if (!fs.existsSync(marker)) return false;
  const value = JSON.parse(fs.readFileSync(marker, 'utf8'));
  if (value?.edition !== 'public' || value.version !== 1) throw Error('Unsupported public edition marker');
  return true;
}

// These ports keep the common artifact host buildable without pulling
// either vendored gallery (or its static images) into the public graph.
export function omitInspirationSurfaces(entryDirectory) {
  return {name:'omit-public-inspiration',setup(build) {
    build.onResolve({filter:/^\.\/creative-art-data\.mjs$/}, args => {
      if (path.basename(args.importer)==='catalog-artwork.jsx') return {path:path.join(entryDirectory,'public-artifact-ports.mjs')};
    });
    build.onResolve({filter:/^\.\/(creative-gallery|creative-player|creative-hero|prompt-gallery)\.jsx$/}, args => {
      if (path.basename(args.importer)!=='desktop-artifacts.jsx') return;
      return {path:path.join(entryDirectory,'public-artifact-ports.mjs')};
    });
  }};
}
