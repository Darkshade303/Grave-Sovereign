"""tools/art/rig — declarative pixel-puppet rig renderer (Step 14).

Rigs, parts and clips are data (tools/art/rig/defs/*.json); this package only interprets them:
    model.py   rig + clip definitions, keyframe interpolation, forward kinematics, pixel snapping, anchors
    raster.py  no-AA rasterisation (supersampled masks, majority vote, orphan cleanup), shading, outlines
    render.py  layer definitions -> per-frame Canvas for every clip x direction x frame; compositing for previews
    checks.py  rig/manifest checks used by tools/check_all.py (check `art-rig`)
Design: docs/systems/rig.md. Deterministic: no randomness and no dict-order dependence in the output.
"""
