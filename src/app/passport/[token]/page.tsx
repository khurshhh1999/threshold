export const instant = false
import { seed } from '@/lib/engine'
import LocalPassport from '@/components/local-passport'

export default async function Passport({ params }: { params: Promise<{ token: string }> }) {
  const { token } = await params
  const household = seed().find((x) => x.id.toLowerCase() === token.toLowerCase())
  return <LocalPassport token={token} initial={household} />
}
