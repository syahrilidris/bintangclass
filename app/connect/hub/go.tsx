'use client'

import { useEffect } from 'react'

export function Go({ href }: { href: string }) {
  useEffect(() => window.location.replace(href), [href])
  return <a href={href} className="btn btn-primary">Open Parent HQ</a>
}
