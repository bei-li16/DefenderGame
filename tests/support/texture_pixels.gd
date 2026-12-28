extends RefCounted
## Read-only test helper. AtlasTexture.get_image() crops before decoding, which
## fails on block-compressed sheets when a cell is not aligned to a block.
## Decode the complete image once and only then sample the requested regions.


static func read(texture: Texture2D) -> Image:
	var pixels := texture.get_image()
	if pixels != null and pixels.is_compressed():
		if pixels.decompress() != OK:
			push_error("Cannot decode texture for pixel checks: " + texture.resource_path)
			return null
	return pixels
