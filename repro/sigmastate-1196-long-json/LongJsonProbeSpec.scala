package org.ergoplatform.http.routes

import io.circe.Json
import io.circe.syntax._
import org.ergoplatform.http.api.ApiCodecs
import org.ergoplatform.modifiers.mempool.ErgoTransaction
import org.ergoplatform.utils.ErgoCorePropertyTest

class LongJsonProbeSpec extends ErgoCorePropertyTest with ApiCodecs {
  import org.ergoplatform.utils.generators.ErgoCoreGenerators._
  import org.ergoplatform.utils.generators.ErgoCoreTransactionGenerators._

  private def kind(j: Option[Json]): String = j.fold("absent")(_.name)

  property("probe: JSON kind of Long fields") {
    val h: Json = defaultHeaderGen.sample.get.asJson
    println(s"PROBE header.timestamp=${kind(h.hcursor.downField("timestamp").focus)} header.nBits=${kind(h.hcursor.downField("nBits").focus)}")
    val txs: Seq[ErgoTransaction] = Iterator.continually(invalidErgoTransactionGen.sample).flatten.take(20).toSeq
    val outs = txs.flatMap(_.asJson.hcursor.downField("outputs").values.get)
    println(s"PROBE outputs=${outs.size} value=${outs.map(o => kind(o.hcursor.downField("value").focus)).distinct.mkString(",")}")
    val assets = outs.flatMap(_.hcursor.downField("assets").values.getOrElse(Nil))
    println(s"PROBE assets=${assets.size} amount=${assets.map(a => kind(a.hcursor.downField("amount").focus)).distinct.mkString(",")}")
  }
}
