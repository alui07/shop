export interface Picture {
  small: string;
  large: string;
}

function pictureFrom(
  files: Record<string, string>,
  smallName: string,
  largeName: string,
): Picture | undefined {
  const byName = new Map(
    Object.entries(files).map(([path, url]) => [path.slice(path.lastIndexOf('/') + 1), url]),
  );
  const small = byName.get(smallName);
  const large = byName.get(largeName);
  return small === undefined || large === undefined ? undefined : { small, large };
}

export function productPicture(files: Record<string, string>, slug: string): Picture | undefined {
  return pictureFrom(files, `${slug}-400.webp`, `${slug}-800.webp`);
}

export function bannerPictureFrom(files: Record<string, string>): Picture | undefined {
  return pictureFrom(files, 'banner-640.webp', 'banner-1024.webp');
}
