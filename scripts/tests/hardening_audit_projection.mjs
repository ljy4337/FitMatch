import {pathToFileURL} from 'node:url'
import {readFileSync} from 'node:fs'
import {join} from 'node:path'
const [root, baseline] = process.argv.slice(2)
const {buildFitEvidence} = await import(pathToFileURL(baseline))
const get=name=>JSON.parse(readFileSync(join(root,name),'utf8'))
const names=get('chosen')
const projected=names.map(name=>{
  const {raw}=get(name+'.in'), out=get(name+'.out')
  const e=buildFitEvidence(raw)
  const rows=e.modelInput.sizes
  const axis=e.modelInput.metricDefinitions
  const compare=Object.values(e.facts)
  const key=f=>[f.code,f.basis,f.unit,f.component,f.representation].join('|')
  const factSignature=f=>[f.sizeId??f.sizeID,key(f),f.cohortKey,f.target,f.center,f.delta,f.count,f.good].join('~')
  const asSet=rows=>rows.map(factSignature).sort().join('\n')
  const match=asSet(compare)===asSet(out.facts.filter(f=>f.comparisonSizeId==null))
  const garmentMatch=JSON.stringify(e.garments.map(g=>g.id).sort())===JSON.stringify(out.garments.map(g=>g.id).sort())
  return {name,match,garmentMatch,status:e.status,
    sizes:rows.map(row=>({measurements:row.measurements.map(([m,v,refs])=>[axis[m][0],v,refs.length]),
      missing:row.missingPrimary.map(allowed=>allowed[0]), comparable:row.comparable})),
    allowedMissing:e.modelInput.missingEvidenceCodes,
    productCategory:e.modelInput.product.category, productSubtype:e.modelInput.product.subtype,
    characteristics:Object.entries(e.modelInput.product.attributes).filter(([, attribute])=>attribute.value!=='unknown').map(([name,attribute])=>[name,attribute.value]),
    materials:e.modelInput.product.materials.length,
    policyPrimary:e.modelInput.policy.primary.map(allowed=>allowed[0]),
    closetCount:e.modelInput.closet.ownerClosetComparable, sampleCount:e.modelInput.closet.sample.length,
    totalCohorts:e.modelInput.closet.cohorts.length, cohortSamples:e.modelInput.closet.cohorts.map(group=>group[7].length)}
})
process.stdout.write(JSON.stringify(projected))
