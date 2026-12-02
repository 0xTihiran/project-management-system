export const ANIMATION_CONFIG = {
  duration: {
    instant: 0,
    fast: 0.15,
    normal: 0.25,
    medium: 0.35,
    slow: 0.5,
    progress: 0.8,
  },

  stagger: {
    fast: 0.04,
    normal: 0.08,
    slow: 0.12,
  },

  distance: {
    small: 4,
    medium: 12,
    large: 24,
  },

  spring: {
    stiffness: 300,
    damping: 28,
    mass: 0.8,
  },

  respectReducedMotion: true,

  targetFrameRate: 60,
} as const;
