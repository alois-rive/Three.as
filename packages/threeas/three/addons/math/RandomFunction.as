// A random number source for the math addons: three.js's SimplexNoise takes
// an object with a `random()` method and MeshSurfaceSampler a function;
// here both take a `RandomFunction`, a function returning a number in
// [0, 1). AnimaScript functions cannot close over variables, so a seeded
// generator is a top-level function with module-level state:
//
//     let seed: u64 = 1;
//     function seeded(): f64 { seed = seed * 16807 % 2147483647; return <f64>(seed - 1) / 2147483646; }
//     const noise = new SimplexNoise(seeded);

export type RandomFunction = () => f64;

/// `Math.random()`, the default random source.
export function mathRandom(): f64 { return Math.random(); }
