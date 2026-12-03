/** The Threshold diamond. Same shape and colour as the site icon in src/app/icon.svg. */
export default function LogoMark({ size = 24 }: { size?: number }) {
  return (
    <svg
      className="logo-diamond"
      width={size}
      height={size}
      viewBox="5 5 54 54"
      aria-hidden="true"
    >
      <path
        d="M32 9 55 32 32 55 9 32Z"
        fill="none"
        stroke="#a9e96a"
        strokeWidth="4.5"
      />
      <path d="M32 21 43 32 32 43 21 32Z" fill="#a9e96a" />
    </svg>
  );
}
