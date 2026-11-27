// Q1: browse audio under €200, best first  (index: category.path + price)
printjson(db.products.find({ "category.path": "Audio", price: { $lte: 200 } })
                        .sort({ rating_avg: -1 }).limit(5).toArray());

// Q2: sale items, red  (index: tags)
printjson(db.products.find({ tags: "sale", "attributes.color": "red" })
                        .limit(5).toArray());

// Q3: aggregation — avg rating per category, min 50 reviews
printjson(db.products.aggregate([
  { $group: { _id: "$category.name",
              avg: { $avg: "$rating_avg" },
              n:   { $sum: "$rating_count" } } },
  { $match: { n: { $gte: 50 } } },
  { $sort: { avg: -1 } }, { $limit: 5 }
]).toArray());

// Q4: aggregation — budget vs premium facet
printjson(db.products.aggregate([
  { $facet: {
      budget:  [ { $match: { price: { $lt: 50 } } },
                 { $sort: { rating_avg: -1 } }, { $limit: 3 },
                 { $project: { name: 1, price: 1, rating_avg: 1 } } ],
      premium: [ { $match: { price: { $gte: 300 } } },
                 { $sort: { rating_avg: -1 } }, { $limit: 3 },
                 { $project: { name: 1, price: 1, rating_avg: 1 } } ]
  } }
]).toArray());

// Q5: multikey — same tag appears in many products (with index reuse)
printjson(db.products.find({ tags: { $in: ["new", "sale"] } })
                        .count());

// Bonus explain: verify IXSCAN after indexing
printjson(db.products.find({ tags: "sale" }).explain("executionStats")
                     .executionStats.executionStages.stage);