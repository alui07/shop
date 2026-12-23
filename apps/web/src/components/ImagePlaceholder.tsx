export function ImagePlaceholder() {
  return (
    <div
      aria-hidden="true"
      data-testid="image-placeholder"
      className="flex aspect-4/3 w-full items-center justify-center rounded-lg bg-muted text-muted-foreground"
    >
      <svg
        viewBox="0 0 24 24"
        fill="none"
        stroke="currentColor"
        strokeWidth="1.5"
        strokeLinejoin="round"
        className="size-8"
      >
        <rect x="3" y="5" width="18" height="14" rx="2" />
        <circle cx="8.5" cy="10" r="1.5" />
        <path d="m4 18 5-5 3 3 3-3 5 5" />
      </svg>
    </div>
  );
}
