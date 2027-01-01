package org.wandernavi

import androidx.compose.runtime.*
import kotlinx.coroutines.*
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.sync.*
import java.io.IOException
import org.json.JSONObject

internal enum class UploadOutcome { RETRY, REVIEW, AUTH, UPLOADED }

internal fun uploadOutcome(error: Exception?): UploadOutcome = when {
    error==null -> UploadOutcome.UPLOADED
    error is ApiError && error.status==401 -> UploadOutcome.AUTH
    error is IOException && (error !is ApiError || error.status in 500..599) -> UploadOutcome.RETRY
    else -> UploadOutcome.REVIEW
}

class RecordingUploads(private val dao: Tracks,private val wait: suspend (Long)->Unit={delay(it)}) {
    private val transfers=Mutex()
    private val changes=Channel<Unit>(Channel.CONFLATED)
    var uploading by mutableStateOf<String?>(null)
        private set

    suspend fun edit(track: Track,delete: Boolean=false) {
        transfers.withLock { if(delete) dao.remove(track) else dao.update(track) }
        if(!delete && track.state=="pending") changes.trySend(Unit)
    }

    // One observer per authenticated session. collectLatest cancels it on disconnect or account change.
    suspend fun watch(server: Api,active: ()->Boolean,refresh: ()->Unit) {
        if(server.uid==null || !server.session.optBoolean("recordingUpload")) return
        watch(server.scope,active,{ track,points ->
            val (path,body)=withContext(Dispatchers.IO) { track.payload(points) }
            if(!active()) throw CancellationException()
            Item(JSONObject(String(server.bytes(path,body))))
        },refresh)
    }

    internal suspend fun watch(scope: String,active: ()->Boolean,send: suspend (Track,List<Fix>)->Item,refresh: ()->Unit) {
        while(active()) {
            changes.tryReceive()
            var changed=false
            var retry=false
            transfers.withLock {
                for(track in dao.pending(scope)) {
                    if(!active() || !track.pending(scope)) return
                    uploading=track.id
                    try {
                        val points=dao.points(track.id)
                        if(!active()) return
                        val failure=try {
                            val result=send(track,points)
                            require(result.id==track.target && result.detail)
                            null
                        } catch (e: CancellationException) {
                            throw e
                        } catch (e: Exception) {
                            e
                        }
                        if(!active()) return
                        when(uploadOutcome(failure)) {
                            UploadOutcome.AUTH -> return
                            UploadOutcome.RETRY -> { retry=true;break }
                            UploadOutcome.REVIEW -> {
                                val issue=(failure as? ApiError)?.message ?: "Prüfe Tour und Begehung."
                                dao.update(track.copy(state="review",issue=issue))
                            }
                            UploadOutcome.UPLOADED -> {
                                dao.update(track.copy(state="uploaded"))
                                changed=true
                            }
                        }
                    } finally { uploading=null }
                }
            }
            if(!active()) return
            if(changed) refresh()
            if(!active()) return
            // Keep the approved recording ID and revision. Never hold the mutex during backoff.
            if(retry) wait(90_000) else changes.receive()
        }
    }
}
