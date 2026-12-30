package org.wandernavi

import kotlin.math.*

fun heading(previous: Double?,north: Double?,magnetic: Double?,accuracy: Double?,course: Double?,speed: Double?): Double? {
    fun degrees(value: Double?)=value?.takeIf { it in 0.0..360.0 }
    val sensor=if(accuracy!=null && accuracy>=0 && accuracy.isFinite()) degrees(north) ?: degrees(magnetic) else null
    val current=sensor ?: degrees(course)?.takeIf { (speed ?: 0.0)>=1.0 } ?: return null
    return if(previous==null || !previous.isFinite()) current else previous+Math.IEEEremainder(current-previous,360.0)*.32
}
class Course(val lines: List<List<Geo>>,durations: List<Double> = emptyList(), total: Double=0.0,
             stops: List<Pair<String,Geo>> = emptyList()) {
    constructor(item: Item):this(item.lines,item.segments.map { it.optDouble("duration",0.0) },
        item.raw.optDouble("duration",0.0),item.stops.filter { it.str("role").ifEmpty { "via" }=="via" }.map { it.str("name") to it.geo() })
    data class Hit(val distance: Double,val offset: Double,val nearest: Geo) {
        fun off(accuracy: Double)=accuracy in 0.0..100.0 && offset>max(50.0,accuracy)
        fun deviation(accuracy: Double)=off(accuracy) || accuracy in 0.0..100.0 && offset>=max(15.0,2*accuracy)
    }
    private data class Edge(val a: Geo,val scale: Double,val dx: Double,val dy: Double,val length: Double,
                            val at: Double,var time: Double?,var elapsed: Double=0.0)
    private val edges=mutableListOf<Edge>()
    private val marks=mutableListOf<Pair<Double,String>>()
    var length=0.0
        private set
    var duration=0.0
        private set
    init {
        var timed=0.0
        var distance=0.0
        for((i,line) in lines.withIndex()) {
            val start=length
            val index=edges.size
            val times=line.mapNotNull { it.seconds }
            val valid=times.size==line.size && times.size>1 && times.last()>times.first() &&
                times.zipWithNext().all {it.first<=it.second}
            for ((a,b) in line.zipWithNext()) {
                val scale=111195*cos(Math.toRadians((a.lat+b.lat)/2))
                val dx=Math.IEEEremainder(b.lon-a.lon,360.0)*scale
                val dy=(b.lat-a.lat)*111195
                val size=hypot(dx,dy)
                if (size<=0) continue
                edges+=Edge(a,scale,dx,dy,size,length,if(valid) b.seconds!!-a.seconds!! else null)
                length+=size
            }
            for(j in index until edges.size) {
                val e=edges[j]
                if(!valid) e.time=durations.getOrNull(i)?.takeIf { it>0 }?.let { it*e.length/(length-start) }
                e.time?.let { timed+=it;distance+=e.length }
            }
        }
        val missing=max(0.0,length-distance)
        val pace=when { missing>0 && total>timed->(total-timed)/missing; distance>0->timed/distance; else->0.0 }
        val estimate=timed+missing*pace
        val factor=if(total>0 && estimate>0) total/estimate else 1.0
        for(e in edges) {
            e.elapsed=duration
            e.time=(e.time ?: e.length*pace)*factor
            duration+=e.time!!
        }
        var previous=0.0
        for ((name,p) in stops) {
            val hit=project(p,previous,previous) ?: continue
            previous=hit.distance
            if (name.isNotBlank()) marks+=previous to name
        }
    }
    fun next(at: Double)=marks.firstOrNull { it.first>at+10 }
    fun remaining(at: Double): Double {
        val e=edges.firstOrNull { it.at+it.length>=at } ?: return 0.0
        return max(0.0,duration-e.elapsed-((at-e.at)/e.length).coerceIn(0.0,1.0)*e.time!!)
    }
    fun project(p: Geo,previous: Double?=null,minimum: Double=0.0): Hit? {
        var best=Double.POSITIVE_INFINITY
        var along=0.0
        var nearest: Geo?=null
        var chosen=Double.POSITIVE_INFINITY
        for (e in edges) {
            val x=Math.IEEEremainder(p.lon-e.a.lon,360.0)*e.scale
            val y=(p.lat-e.a.lat)*111195
            val t=((x*e.dx+y*e.dy)/(e.length*e.length)).coerceIn(0.0,1.0)
            val gap=hypot(x-t*e.dx,y-t*e.dy)
            val progress=e.at+t*e.length
            if(progress+.1<minimum) continue
            if(gap<best) {
                best=gap
                nearest=Geo(e.a.lat+t*e.dy/111195,Math.IEEEremainder(e.a.lon+if(e.scale==0.0) 0.0 else t*e.dx/e.scale,360.0))
            }
            if(gap>best+10) continue
            if(chosen<=best+10 && if(previous==null) chosen<=gap+.1 else abs(previous-along)<=abs(previous-progress)) continue
            chosen=gap; along=progress
        }
        return nearest?.let { Hit(along,best,it) }
    }
}
