export const ACCESSORIES = Object.freeze({
 none: '经典', band: '头带', beanie: '针织帽', bow: '蝴蝶结', cat: '猫耳', crown: '皇冠',
 fedora: '礼帽', flower: '小花', halo: '光环', hard: '安全帽', headphones: '耳机',
 party: '派对帽', top: '高礼帽', wizard: '巫师帽',
});

const legacyAccessories = Object.freeze({
 blob: 'none', square: 'hard', circle: 'headphones', triangle: 'wizard', hexagon: 'crown',
 diamond: 'fedora', star: 'party', cloud: 'beanie', sparkle: 'halo', clover: 'cat',
 heart: 'bow', teardrop: 'band', tablet: 'headphones', house: 'top',
});

export function canonicalAccessory(value) {
 if (Object.hasOwn(ACCESSORIES, value)) return value;
 return Object.hasOwn(legacyAccessories, value) ? legacyAccessories[value] : 'none';
}

export const COLORS = Object.freeze({
 ink: '#3D3B36', clay: '#C6613F', coral: '#DE886D', sand: '#BA9A6C', sage: '#84987B',
 slate: '#708B9C', rose: '#B57D8D', black: '#000000', brown: '#936439', red: '#FF263C',
 orange: '#FF6700', yellow: '#FF9800', green: '#00C972', cyan: '#00BCA6', blue: '#1084FE',
 violet: '#9159FE', magenta: '#FF309B', gray: '#777777',
});

export const STATES = ['idle', 'sleeping', 'spawning', 'thinking', 'working', 'sending', 'receiving', 'collaborating', 'approval', 'completed', 'error', 'retiring', 'listening', 'transcribing', 'speaking', 'muted', 'pairing-ready'];
